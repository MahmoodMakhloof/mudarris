import { HEADER, type Tokens } from './emit-css';

export function emitTs(t: Tokens): string {
  return `${HEADER}\nexport const tokens = ${JSON.stringify(t, null, 2)} as const;\n\nexport type Tokens = typeof tokens;\n`;
}
