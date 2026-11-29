import { v7 } from 'uuid';

/** All primary keys are uuid v7, generated in the API. */
export const newId = (): string => v7();
