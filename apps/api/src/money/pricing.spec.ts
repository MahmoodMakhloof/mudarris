import { classPrice, computeInvoiceAmount, dueDay, effectivePricingKey, PricingInputs, PricingSource, pricingInputsFor } from './pricing';

const GROUP_ID = '11111111-1111-4111-8111-111111111111';

type StudentOverrides = Partial<PricingSource['student']>;
type GroupOverrides = Partial<NonNullable<PricingSource['group']>>;

function source(o: {
  month?: string;
  student?: StudentOverrides;
  group?: GroupOverrides | null;
  profile?: Partial<PricingSource['profile']>;
  calendarPercent?: number;
} = {}): PricingSource {
  return {
    month: o.month ?? '2026-11',
    student: {
      joinDate: '2026-09-01',
      groupId: o.group === null ? null : GROUP_ID,
      isPrivate: false,
      customMonthlyFee: null,
      discountType: 'none',
      discountValue: '0.00',
      discountIsPercent: true,
      ...o.student,
    },
    group:
      o.group === null
        ? null
        : {
            id: GROUP_ID,
            status: 'active',
            billingMode: 'monthly',
            pricePerMonth: '250.00',
            pricePerSession: '75.50',
            ...o.group,
          },
    profile: { halfMonthThreshold: 15, siblingDiscountPercent: '50.00', ...o.profile },
    calendarPercent: o.calendarPercent ?? 100,
  };
}

/** Source → amount, failing the test if unexpectedly not billable. */
function amount(src: PricingSource, sessions = 0) {
  const p = pricingInputsFor(src);
  if (!p) throw new Error('expected billable');
  return computeInvoiceAmount(p, sessions);
}

const amt = (gross: string, discount: string, net: string) => ({ gross, discount, net });

describe('pricingInputsFor + computeInvoiceAmount', () => {
  describe('monthly: half month and calendar percent', () => {
    it.each<[string, PricingSource, ReturnType<typeof amt>]>([
      ['join on threshold day of the month → half', source({ student: { joinDate: '2026-11-15' } }), amt('125.00', '0.00', '125.00')],
      ['join day before threshold → full', source({ student: { joinDate: '2026-11-14' } }), amt('250.00', '0.00', '250.00')],
      ['join in an earlier month → full', source({ student: { joinDate: '2026-10-20' } }), amt('250.00', '0.00', '250.00')],
      ['no join date → full', source({ student: { joinDate: null } }), amt('250.00', '0.00', '250.00')],
      ['calendar 50 → 125.00', source({ calendarPercent: 50 }), amt('125.00', '0.00', '125.00')],
      ['calendar 33 → 82.50 rounds half-up to 83.00', source({ calendarPercent: 33 }), amt('83.00', '0.00', '83.00')],
      [
        'half month + calendar 33 → 41.25 rounds to 41.00',
        source({ student: { joinDate: '2026-11-20' }, calendarPercent: 33 }),
        amt('41.00', '0.00', '41.00'),
      ],
      [
        'half of an odd piastre fee rounds half-up to a piastre',
        source({ student: { joinDate: '2026-11-20' }, group: { pricePerMonth: '75.55' } }),
        amt('37.78', '0.00', '37.78'),
      ],
    ])('%s', (_name, src, expected) => expect(amount(src)).toEqual(expected));

    it('pricing snapshot for a half month with calendar percent', () => {
      expect(pricingInputsFor(source({ student: { joinDate: '2026-11-15' }, calendarPercent: 33 }))).toEqual<PricingInputs>({
        mode: 'monthly',
        groupId: GROUP_ID,
        unitPrice: '250.00',
        halfMonth: true,
        calendarPercent: 33,
        discount: { type: 'none', value: '0.00', isPercent: true, siblingPercent: '50.00' },
      });
    });
  });

  describe('holiday (calendar 0)', () => {
    it('monthly group → null', () => expect(pricingInputsFor(source({ calendarPercent: 0 }))).toBeNull());
    it('private monthly fee → null', () =>
      expect(pricingInputsFor(source({ group: null, student: { isPrivate: true, customMonthlyFee: '600.00' }, calendarPercent: 0 }))).toBeNull());
    it('per-session group → billable, calendar forced to 100', () => {
      const p = pricingInputsFor(source({ group: { billingMode: 'per_session' }, calendarPercent: 0 }));
      expect(p).not.toBeNull();
      expect(p).toMatchObject({ mode: 'per_session', calendarPercent: 100, halfMonth: false });
    });
  });

  describe('discounts', () => {
    it.each<[string, PricingSource, ReturnType<typeof amt>]>([
      ['sibling with profile 50.00', source({ student: { discountType: 'sibling' } }), amt('250.00', '125.00', '125.00')],
      [
        'sibling uses the profile percent, not the student value',
        source({ student: { discountType: 'sibling', discountValue: '90.00' }, profile: { siblingDiscountPercent: '10.00' } }),
        amt('250.00', '25.00', '225.00'),
      ],
      [
        'custom 10% of 333.33 → 33.33',
        source({ group: { pricePerMonth: '333.33' }, student: { discountType: 'custom', discountValue: '10.00', discountIsPercent: true } }),
        amt('333.33', '33.33', '300.00'),
      ],
      [
        'custom fixed 400.00 caps at gross',
        source({ student: { discountType: 'custom', discountValue: '400.00', discountIsPercent: false } }),
        amt('250.00', '250.00', '0.00'),
      ],
      [
        'custom fixed 40.00',
        source({ student: { discountType: 'custom', discountValue: '40.00', discountIsPercent: false } }),
        amt('250.00', '40.00', '210.00'),
      ],
      [
        'custom fixed -40.00 (stored snapshot) clamps to 0 → discount 0.00',
        source({ student: { discountType: 'custom', discountValue: '-40.00', discountIsPercent: false } }),
        amt('250.00', '0.00', '250.00'),
      ],
      ['free → net 0.00', source({ student: { discountType: 'free' } }), amt('250.00', '250.00', '0.00')],
      [
        'custom 150% (stored snapshot) clamps to gross → net 0.00',
        source({ student: { discountType: 'custom', discountValue: '150.00', discountIsPercent: true } }),
        amt('250.00', '250.00', '0.00'),
      ],
      [
        'sibling 150% (stored snapshot) clamps to gross → net 0.00',
        source({ student: { discountType: 'sibling' }, profile: { siblingDiscountPercent: '150.00' } }),
        amt('250.00', '250.00', '0.00'),
      ],
      [
        'none ignores a leftover value',
        source({ student: { discountType: 'none', discountValue: '30.00', discountIsPercent: true } }),
        amt('250.00', '0.00', '250.00'),
      ],
      [
        'discount applies after half month and calendar rounding',
        source({ student: { joinDate: '2026-11-20', discountType: 'sibling' }, calendarPercent: 33 }),
        amt('41.00', '20.50', '20.50'),
      ],
    ])('%s', (_name, src, expected) => expect(amount(src)).toEqual(expected));
  });

  describe('private students', () => {
    it('custom fee 600.00 in a 250.00 group → 600.00', () => {
      const src = source({ student: { isPrivate: true, customMonthlyFee: '600.00' } });
      expect(pricingInputsFor(src)).toMatchObject({ mode: 'monthly', groupId: GROUP_ID, unitPrice: '600.00' });
      expect(amount(src)).toEqual(amt('600.00', '0.00', '600.00'));
    });
    it('custom fee overrides a per-session group → monthly', () => {
      const src = source({ group: { billingMode: 'per_session' }, student: { isPrivate: true, customMonthlyFee: '600.00' } });
      expect(pricingInputsFor(src)).toMatchObject({ mode: 'monthly', unitPrice: '600.00' });
      expect(amount(src, 3)).toEqual(amt('600.00', '0.00', '600.00'));
    });
    it('no group and fee 600.00 → 600.00, mode monthly', () => {
      const src = source({ group: null, student: { isPrivate: true, customMonthlyFee: '600.00' } });
      expect(pricingInputsFor(src)).toMatchObject({ mode: 'monthly', groupId: null, unitPrice: '600.00' });
      expect(amount(src)).toEqual(amt('600.00', '0.00', '600.00'));
    });
    it('private with a deleted group still bills the custom fee, groupId null', () => {
      const src = source({ group: { status: 'deleted' }, student: { isPrivate: true, customMonthlyFee: '600.00' } });
      expect(pricingInputsFor(src)).toMatchObject({ mode: 'monthly', groupId: null, unitPrice: '600.00' });
    });
    it('private flag without a custom fee uses the group price', () =>
      expect(amount(source({ student: { isPrivate: true, customMonthlyFee: null } }))).toEqual(amt('250.00', '0.00', '250.00')));
    it('custom fee without the private flag is ignored', () =>
      expect(amount(source({ student: { isPrivate: false, customMonthlyFee: '600.00' } }))).toEqual(amt('250.00', '0.00', '250.00')));
  });

  describe('not billable', () => {
    it('no group and not private → null', () => expect(pricingInputsFor(source({ group: null }))).toBeNull());
    it('private without fee and no group → null', () =>
      expect(pricingInputsFor(source({ group: null, student: { isPrivate: true } }))).toBeNull());
    it('deleted group → null', () => expect(pricingInputsFor(source({ group: { status: 'deleted' } }))).toBeNull());
  });

  describe('per session', () => {
    const ps = { billingMode: 'per_session' as const };
    it('75.50 × 3 → 226.50', () => expect(amount(source({ group: ps }), 3)).toEqual(amt('226.50', '0.00', '226.50')));
    it('half month and calendar 50 are ignored', () => {
      const src = source({ group: ps, student: { joinDate: '2026-11-20' }, calendarPercent: 50 });
      expect(pricingInputsFor(src)).toMatchObject({ mode: 'per_session', unitPrice: '75.50', halfMonth: false, calendarPercent: 100 });
      expect(amount(src, 3)).toEqual(amt('226.50', '0.00', '226.50'));
    });
    it('× 0 → 0.00', () => expect(amount(source({ group: ps }), 0)).toEqual(amt('0.00', '0.00', '0.00')));
    it('a group that charges for absence says so in the snapshot, and only by the class', () => {
      expect(pricingInputsFor(source({ group: { ...ps, chargeAbsence: true } }))).toMatchObject({ absences: true });
      expect(pricingInputsFor(source({ group: { ...ps, chargeAbsence: false } }))).not.toHaveProperty('absences');
      expect(pricingInputsFor(source({ group: { chargeAbsence: true } }))).not.toHaveProperty('absences');
    });
    it('sibling discount on per-session gross', () =>
      expect(amount(source({ group: ps, student: { discountType: 'sibling' } }), 3)).toEqual(amt('226.50', '113.25', '113.25')));
    it('rejects a negative or fractional session count', () => {
      const p = pricingInputsFor(source({ group: ps }))!;
      expect(() => computeInvoiceAmount(p, -1)).toThrow();
      expect(() => computeInvoiceAmount(p, 1.5)).toThrow();
    });
  });
});

describe('classPrice', () => {
  const by = (o: Parameters<typeof source>[0] = {}) => source({ ...o, group: { billingMode: 'per_session', pricePerSession: '50.00', ...o.group } });

  it('is what he pays for one, and nothing for who pays by the month or pays nothing', () => {
    expect(classPrice(by())).toBe(5000n);
    expect(classPrice(by({ student: { discountType: 'custom', discountValue: '10', discountIsPercent: true } }))).toBe(4500n);
    // 20 pounds off the month are not 20 off each class.
    expect(classPrice(by({ student: { discountType: 'custom', discountValue: '20.00', discountIsPercent: false } }))).toBe(5000n);
    expect(classPrice(by({ student: { discountType: 'free' } }))).toBeNull();
    expect(classPrice(by({ group: { pricePerSession: '0.00' } }))).toBeNull();
    expect(classPrice(by({ student: { isPrivate: true, customMonthlyFee: '600.00' } }))).toBeNull();
    expect(classPrice(source())).toBeNull();
    expect(classPrice(source({ group: null }))).toBeNull();
  });
});

describe('dueDay', () => {
  it('who bills late collects by the end of the month, whoever joined when', () => {
    expect(dueDay('2026-12', 25, 'monthly', null)).toBe('2026-12-31');
    expect(dueDay('2026-02', 16, 'monthly', '2026-02-20')).toBe('2026-02-28');
  });
  it('who bills early collects on that day, and from a student who joined later on the day he joined', () => {
    expect(dueDay('2026-12', 1, 'monthly', null)).toBe('2026-12-01');
    expect(dueDay('2026-12', 15, 'monthly', '2026-12-01')).toBe('2026-12-15');
    expect(dueDay('2026-12', 1, 'monthly', '2026-12-20')).toBe('2026-12-20');
    expect(dueDay('2026-12', 1, 'monthly', '2026-11-20')).toBe('2026-12-01');
    // Paid ahead of the month he starts in.
    expect(dueDay('2026-12', 1, 'monthly', '2027-01-01')).toBe('2026-12-01');
  });
  it('by the class, the sum is known when the month ends', () => {
    expect(dueDay('2026-12', 1, 'per_session', null)).toBe('2026-12-31');
  });
});

describe('effectivePricingKey', () => {
  const base: PricingInputs = {
    mode: 'per_session',
    groupId: null,
    unitPrice: '75.00',
    halfMonth: false,
    calendarPercent: 100,
    discount: { type: 'none', value: '0.00', isPercent: true, siblingPercent: '10.00' },
  };
  const withDiscount = (d: Partial<PricingInputs['discount']>, p: Partial<PricingInputs> = {}) => ({ ...base, ...p, discount: { ...base.discount, ...d } });

  it('ignores discount fields the effective discount does not use', () => {
    expect(effectivePricingKey(withDiscount({ siblingPercent: '20.00', value: '5.00', isPercent: false }))).toBe(effectivePricingKey(base));
    expect(effectivePricingKey(withDiscount({ type: 'free', siblingPercent: '20.00' }))).toBe(effectivePricingKey(withDiscount({ type: 'free' })));
    expect(effectivePricingKey(withDiscount({ type: 'custom', siblingPercent: '20.00', value: '5.00' }))).toBe(effectivePricingKey(withDiscount({ type: 'custom', value: '5.00' })));
    expect(effectivePricingKey(withDiscount({ type: 'sibling', value: '9.00', isPercent: false }))).toBe(effectivePricingKey(withDiscount({ type: 'sibling' })));
  });

  it('changes with mode, unit price and the fields the effective discount uses', () => {
    const k = effectivePricingKey(base);
    expect(effectivePricingKey({ ...base, mode: 'monthly' })).not.toBe(k);
    expect(effectivePricingKey({ ...base, unitPrice: '80.00' })).not.toBe(k);
    expect(effectivePricingKey({ ...base, absences: true })).not.toBe(k);
    expect(effectivePricingKey(withDiscount({ type: 'sibling', siblingPercent: '20.00' }))).not.toBe(effectivePricingKey(withDiscount({ type: 'sibling' })));
    expect(effectivePricingKey(withDiscount({ type: 'custom', value: '6.00' }))).not.toBe(effectivePricingKey(withDiscount({ type: 'custom', value: '5.00' })));
    expect(effectivePricingKey(withDiscount({ type: 'custom', isPercent: false }))).not.toBe(effectivePricingKey(withDiscount({ type: 'custom' })));
    expect(effectivePricingKey(withDiscount({ type: 'free' }))).not.toBe(k);
  });
});
