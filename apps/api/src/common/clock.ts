/** Injectable wall clock (epoch ms) so time-dependent logic can be tested without sleeping. */
export const CLOCK = Symbol('CLOCK');
export type Clock = () => number;
