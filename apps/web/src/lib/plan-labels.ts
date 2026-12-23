// How a plan reads in Arabic, on the pricing page and in the admin panel alike. Client-safe.

/** EGP the way people write it: thousands with a comma, piastres only when there are any ("1990.00" -> «1,990»). */
export function egpNumber(egp: string | number): string {
  const n = Number(egp);
  return n.toLocaleString('en-US', Number.isInteger(n) ? {} : { minimumFractionDigits: 2, maximumFractionDigits: 2 });
}

/** «لحد 120 طالب», «لحد 5 طلاب», «طلاب من غير حد». */
export function studentsLabel(n: number | null): string {
  if (n === null) return 'طلاب من غير حد';
  if (n === 1) return 'طالب واحد';
  if (n === 2) return 'طالبين اتنين';
  return `لحد ${n.toLocaleString('en-US')} ${n <= 10 ? 'طلاب' : 'طالب'}`;
}

/** «مساعد واحد», «مساعدين اتنين», «5 مساعدين», «15 مساعد». */
export function assistantsLabel(n: number): string {
  if (n === 0) return 'من غير مساعدين';
  if (n === 1) return 'مساعد واحد';
  if (n === 2) return 'مساعدين اتنين';
  return n <= 10 ? `${n} مساعدين` : `${n.toLocaleString('en-US')} مساعد`;
}

/** What paying for a year gives: whole free months when it comes out even, else the pounds saved. Null when nothing. */
export function yearlyGift(monthEgp: string | number, yearEgp: string | number): string | null {
  // In piastres, so 99.50 x 12 is exact.
  const month = Math.round(Number(monthEgp) * 100);
  const saved = month * 12 - Math.round(Number(yearEgp) * 100);
  if (!(month > 0) || !(saved > 0)) return null;
  const free = saved / month;
  if (!Number.isInteger(free)) return `بتوفّر ${egpNumber(saved / 100)} ج`;
  return free === 1 ? 'شهر هدية' : free === 2 ? 'شهرين هدية' : `${free} ${free <= 10 ? 'شهور' : 'شهر'} هدية`;
}
