import { canonicalJson } from '../common/canonical-json';
import { lastDayOfMonth, monthOf } from '../common/dates';
import { formatMoney, maxMoney, minMoney, parseMoney, percentOf } from '../common/money';

/** Stored as `invoices.pricing` (jsonb): the snapshot a paid invoice keeps. */
export interface PricingInputs {
  mode: 'monthly' | 'per_session';
  groupId: string | null;
  /** Monthly fee (private override applied) or per-session price. */
  unitPrice: string;
  /** Monthly only: joined in the invoice month on or after `halfMonthThreshold`. */
  halfMonth: boolean;
  /** Monthly only, 1..100 (0 never reaches here: unbillable). Always 100 for per-session. */
  calendarPercent: number;
  /** Per-session only: a class the student missed counts too. Left out when it does not, as in every snapshot before it existed. */
  absences?: true;
  discount: { type: 'none' | 'sibling' | 'free' | 'custom'; value: string; isPercent: boolean; siblingPercent: string };
}

export interface PricingSource {
  month: string;
  student: {
    joinDate: string | null;
    groupId: string | null;
    isPrivate: boolean;
    customMonthlyFee: string | null;
    discountType: PricingInputs['discount']['type'];
    discountValue: string;
    discountIsPercent: boolean;
  };
  group: {
    id: string;
    status: string;
    billingMode: 'monthly' | 'per_session';
    pricePerMonth: string;
    pricePerSession: string;
    chargeAbsence?: boolean;
  } | null;
  profile: { halfMonthThreshold: number; siblingDiscountPercent: string };
  /** 100 when the month has no billing_calendar row. */
  calendarPercent: number;
}

export interface InvoiceAmount {
  gross: string;
  discount: string;
  net: string;
}

/** Billing rules → pricing snapshot for one student-month. `null` = not billable. */
export function pricingInputsFor(src: PricingSource): PricingInputs | null {
  const { student, profile } = src;
  const group = src.group && src.group.status !== 'deleted' ? src.group : null;
  const privateFee = student.isPrivate && student.customMonthlyFee != null ? student.customMonthlyFee : null;
  if (!group && privateFee == null) return null;

  const mode: PricingInputs['mode'] = privateFee != null || !group ? 'monthly' : group.billingMode;
  if (mode === 'monthly' && src.calendarPercent === 0) return null; // holiday month

  const unitPrice = mode === 'per_session' ? group!.pricePerSession : (privateFee ?? group!.pricePerMonth);
  const joinDate = student.joinDate;
  const halfMonth =
    mode === 'monthly' &&
    joinDate != null &&
    monthOf(joinDate) === src.month &&
    Number(joinDate.slice(8, 10)) >= profile.halfMonthThreshold;

  return {
    mode,
    groupId: group ? group.id : null,
    unitPrice,
    halfMonth,
    calendarPercent: mode === 'monthly' ? src.calendarPercent : 100,
    ...(mode === 'per_session' && group!.chargeAbsence ? { absences: true as const } : {}),
    discount: {
      type: student.discountType,
      value: student.discountValue,
      isPercent: student.discountIsPercent,
      siblingPercent: profile.siblingDiscountPercent,
    },
  };
}

/**
 * The 0.00 snapshot of a student-month with no billable rule: the invoice a payment needs
 * (ensureInvoice allowUnbillable) and the target of a repricing proposal to zero.
 */
export function unbillablePricing(src: PricingSource): PricingInputs {
  return {
    mode: 'monthly',
    groupId: null,
    unitPrice: '0.00',
    halfMonth: false,
    calendarPercent: src.calendarPercent,
    discount: { type: 'none', value: '0.00', isPercent: true, siblingPercent: src.profile.siblingDiscountPercent },
  };
}

/** A teacher whose invoices come out up to this day of the month collects the month at its start; from then on, at its end. */
export const EARLY_BILL_DAY = 15;

/**
 * The day a month is asked for; the grace days come after it. Who bills early in the month collects it then: on the bill day, or on
 * the day the student joined when that was later. Who bills late has until the month ends, and so does who charges by the class,
 * whose sum is known only then.
 */
export function dueDay(month: string, billDay: number, mode: PricingInputs['mode'], joinDate: string | null): string {
  if (billDay > EARLY_BILL_DAY || mode === 'per_session') return lastDayOfMonth(month);
  const day = `${month}-${String(billDay).padStart(2, '0')}`;
  return joinDate !== null && monthOf(joinDate) === month && joinDate > day ? joinDate : day;
}

/** Pure amount from a pricing snapshot. `sessionCount` matters only for per-session. */
export function computeInvoiceAmount(p: PricingInputs, sessionCount: number): InvoiceAmount {
  const unit = parseMoney(p.unitPrice);
  let gross: bigint;
  if (p.mode === 'per_session') {
    if (!Number.isSafeInteger(sessionCount) || sessionCount < 0) throw new Error(`Invalid session count: ${sessionCount}`);
    gross = unit * BigInt(sessionCount);
  } else {
    const fee = p.halfMonth ? (unit + 1n) / 2n : unit; // half-up to 1 piastre (unit >= 0)
    gross = p.calendarPercent < 100 ? percentOf(fee, p.calendarPercent, 'pound') : fee;
  }

  const d = p.discount;
  let discount: bigint;
  switch (d.type) {
    case 'none':
      discount = 0n;
      break;
    case 'free':
      discount = gross;
      break;
    case 'sibling':
      discount = percentOf(gross, d.siblingPercent, 'piastre');
      break;
    case 'custom':
      discount = d.isPercent ? percentOf(gross, d.value, 'piastre') : minMoney(parseMoney(d.value), gross);
      break;
    default:
      throw new Error(`Unknown discount type: ${String((d as { type: unknown }).type)}`);
  }
  // A stored jsonb snapshot may carry a >100% percent or a negative value: clamp to [0, gross] (R5).
  discount = maxMoney(0n, minMoney(discount, gross));

  return { gross: formatMoney(gross), discount: formatMoney(discount), net: formatMoney(gross - discount) };
}

/**
 * What one more class costs the student, for saying how many his credit covers. Null when he does not pay by the class, or pays nothing
 * for it. A discount of a fixed sum comes off the month once, so it says nothing about one class.
 */
export function classPrice(src: PricingSource): bigint | null {
  const p = pricingInputsFor(src);
  if (p?.mode !== 'per_session') return null;
  const perClass: PricingInputs = p.discount.type === 'custom' && !p.discount.isPercent ? { ...p, discount: { ...p.discount, type: 'none' } } : p;
  const net = parseMoney(computeInvoiceAmount(perClass, 1).net);
  return net > 0n ? net : null;
}

/**
 * What a pricing snapshot actually bills by (ruling R11, per-session proposals keyed on pricing):
 * mode, unit price, whether absences count, and the EFFECTIVE discount only. `siblingPercent` counts only for a sibling
 * discount and `value`/`isPercent` only for a custom one, so editing a discount field that does
 * not apply (e.g. the tenant sibling % for a no-discount student) changes nothing.
 */
export function effectivePricingKey(p: PricingInputs): string {
  const d = p.discount;
  const discount =
    d.type === 'sibling'
      ? { type: d.type, siblingPercent: d.siblingPercent }
      : d.type === 'custom'
        ? { type: d.type, value: d.value, isPercent: d.isPercent }
        : { type: d.type };
  return canonicalJson({ mode: p.mode, unitPrice: p.unitPrice, discount, ...(p.absences ? { absences: true } : {}) });
}
