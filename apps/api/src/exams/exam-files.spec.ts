import { createHash } from 'node:crypto';
import { canonicalJson } from '../common/canonical-json';
import { buildExamFile, examSummary, type SnapshotQuestion } from './exam-files.service';

const EXAM = '0b9f6c1e-6a52-4c9e-9d1a-0f2a3b4c5d6e';
const content = (over: Partial<SnapshotQuestion['content']> = {}): SnapshotQuestion['content'] => ({
  text: 'q', textAr: null, imageId: null, optionCount: null, options: null, optionsAr: null, optionsInImage: false, explanation: null, explanationImageId: null, ...over,
});
const q = (over: Partial<SnapshotQuestion>): SnapshotQuestion => ({
  id: '11111111-1111-4111-8111-111111111111', position: 0, type: 'mcq', isBonus: false, marks: '1.00', difficulty: 'easy',
  content: content({ optionCount: 2, options: ['a', 'b'] }), correctOptions: [0], acceptedAnswers: null, cancelled: false, ...over,
});

describe('buildExamFile', () => {
  const mcq = q({ content: content({ optionCount: 2, options: ['a', 'b'], imageId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' }) });
  const essay = q({ id: '22222222-2222-4222-8222-222222222222', position: 1, type: 'essay', marks: '5.00', correctOptions: null, content: content({ imageId: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb' }) });

  it('hash = sha256 of the canonical file without its hash; body is the canonical file with it', () => {
    const f = buildExamFile(EXAM, 'questions', [essay, mcq])!;
    const parsed = JSON.parse(f.body.toString('utf8'));
    expect(parsed.questions.map((x: { position: number }) => x.position)).toEqual([0, 1]);
    const { hash, ...rest } = parsed;
    expect(hash).toBe(f.hash);
    expect(createHash('sha256').update(canonicalJson(rest)).digest('hex')).toBe(f.hash);
    expect(f.body.toString('utf8')).toBe(canonicalJson(parsed));
    expect(f.imageIds).toEqual(['aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb']);
    expect(parsed.questions[0]).toMatchObject({ correctOptions: [0], acceptedAnswers: null, options: ['a', 'b'] });
  });

  it('essays: only essays, no key fields; null when there are none', () => {
    const f = buildExamFile(EXAM, 'essays', [mcq, essay])!;
    const parsed = JSON.parse(f.body.toString('utf8'));
    expect(parsed.set).toBe('essays');
    expect(parsed.questions).toHaveLength(1);
    expect(Object.keys(parsed.questions[0])).not.toContain('correctOptions');
    expect(Object.keys(parsed.questions[0])).not.toContain('acceptedAnswers');
    expect(f.imageIds).toEqual(['bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb']);
    expect(buildExamFile(EXAM, 'essays', [mcq])).toBeNull();
    expect(buildExamFile(EXAM, 'questions', [])).toBeNull();
  });

  it('any content, marks or cancel change changes the hash; set and exam are part of it', () => {
    const h = buildExamFile(EXAM, 'questions', [mcq])!.hash;
    expect(buildExamFile(EXAM, 'questions', [{ ...mcq, marks: '2.00' }])!.hash).not.toBe(h);
    expect(buildExamFile(EXAM, 'questions', [{ ...mcq, cancelled: true }])!.hash).not.toBe(h);
    expect(buildExamFile(EXAM, 'questions', [{ ...mcq, content: { ...mcq.content, text: 'other' } }])!.hash).not.toBe(h);
    expect(buildExamFile('0b9f6c1e-6a52-4c9e-9d1a-0f2a3b4c5d6f', 'questions', [mcq])!.hash).not.toBe(h);
    expect(buildExamFile(EXAM, 'essays', [essay])!.hash).not.toBe(buildExamFile(EXAM, 'questions', [essay])!.hash);
  });
});

describe('examSummary', () => {
  it('pool sums non-bonus marks, cancelled included (R8: matches result totalMarks); null past 9999.99', () => {
    const qs = [q({ marks: '2.50' }), q({ marks: '1.25', isBonus: true }), q({ marks: '3.00', cancelled: true }), q({ type: 'essay', marks: '4.00' })];
    expect(examSummary(qs)).toEqual({ questionCount: 4, essayCount: 1, bonusCount: 1, marksPool: '9.50' });
    expect(examSummary([q({ marks: '9999.99' }), q({ marks: '0.01' })]).marksPool).toBeNull();
    expect(examSummary([]).marksPool).toBe('0.00');
  });
});
