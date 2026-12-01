import { familyExamSummary, familyPercent, type FamilyExamRow } from './exam.view';

const row: FamilyExamRow = {
  examId: '11111111-1111-4111-8111-111111111111',
  title: 'Quiz',
  subject: 'Math',
  examDate: '2026-12-10',
  status: 'submitted',
  essayState: 'approved',
  effectiveScore: '17.50',
  totalMarks: '20.00',
  percentage: '87.50',
  shownAt: new Date('2026-12-10T09:30:00.000Z'),
};

describe('family exam view', () => {
  it('familyPercent: a 2-decimal percentage string to a number; malformed throws', () => {
    expect(familyPercent('87.50')).toBe(87.5);
    expect(familyPercent('100.00')).toBe(100);
    expect(familyPercent('0.00')).toBe(0);
    expect(() => familyPercent('1e2')).toThrow();
    expect(() => familyPercent('87.5')).toThrow();
  });

  it('maps to exactly the family summary keys', () => {
    expect(familyExamSummary(row)).toEqual({
      examId: row.examId, title: 'Quiz', subject: 'Math', examDate: '2026-12-10', status: 'graded',
      score: '17.50', totalMarks: '20.00', percent: 87.5, submittedAt: '2026-12-10T09:30:00.000Z',
    });
  });

  it('a pending essay is essay_pending with no marks', () => {
    expect(familyExamSummary({ ...row, essayState: 'pending' })).toMatchObject({ status: 'essay_pending', score: null, totalMarks: null, percent: null });
  });
});
