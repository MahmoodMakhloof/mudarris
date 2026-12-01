import { scheduleItems } from './student.view';

describe('scheduleItems', () => {
  it('keeps well-formed items and whitelists keys', () => {
    expect(scheduleItems([{ day: 'sunday', time: '16:30', durationMinutes: 90, location: 'Room 2', extra: 'x' }, { day: 'monday', time: '09:00', durationMinutes: 60, location: '' }])).toEqual([
      { day: 'sunday', time: '16:30', durationMinutes: 90, location: 'Room 2' },
      { day: 'monday', time: '09:00', durationMinutes: 60 },
    ]);
  });

  it('M4: skips malformed items instead of passing undefined keys through', () => {
    const good = { day: 'friday', time: '10:00', durationMinutes: 45 };
    expect(
      scheduleItems([
        null,
        'x',
        42,
        {},
        { day: 'funday', time: '10:00', durationMinutes: 45 },
        { day: 'friday', time: '25:00', durationMinutes: 45 },
        { day: 'friday', time: '10:00' },
        { day: 'friday', time: '10:00', durationMinutes: '45' },
        { day: 'friday', time: '10:00', durationMinutes: 0 },
        good,
      ]),
    ).toEqual([good]);
    expect(scheduleItems({ not: 'an array' })).toEqual([]);
    expect(scheduleItems(null)).toEqual([]);
  });
});
