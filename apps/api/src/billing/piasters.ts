import { parseMoney } from '../common/money';

/** EGP money string with exactly two decimals ("199.00") to integer piasters. A bare "1990" throws. */
export function toPiasters(egp: string): bigint {
  if (typeof egp !== 'string' || !/^\d+\.\d{2}$/.test(egp)) throw new Error(`Malformed money value: ${String(egp).slice(0, 40)}`);
  return parseMoney(egp);
}
