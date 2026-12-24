import { Permission } from './permission.enum';
import { ROLE_PRESETS, STAFF_ROLES } from './role-presets';

describe('ROLE_PRESETS', () => {
  it.each(STAFF_ROLES)('%s: edit_invoices implies view_payments and view_invoices', (role) => {
    const p = ROLE_PRESETS[role];
    if (p.includes(Permission.EditInvoices)) {
      expect(p).toContain(Permission.ViewPayments);
      expect(p).toContain(Permission.ViewInvoices);
    }
  });
  it('only who takes money can change or undo it, and both write to the parents', () => {
    for (const role of STAFF_ROLES) {
      const p = ROLE_PRESETS[role];
      expect([role, p.includes(Permission.EditInvoices)]).toEqual([role, p.includes(Permission.CollectPayments)]);
      expect(p).toContain(Permission.SendWhatsapp);
    }
  });
  it('cashier and assistant can see payments; neither has duplicates', () => {
    for (const role of ['cashier', 'assistant'] as const) {
      expect(ROLE_PRESETS[role]).toContain(Permission.ViewPayments);
      expect(new Set(ROLE_PRESETS[role]).size).toBe(ROLE_PRESETS[role].length);
    }
  });
});
