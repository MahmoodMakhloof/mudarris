// Registered with `node --import`: makes the server-only modules fail to resolve, so a
// test can prove the pure entry never loads them.
import { register } from 'node:module';

register(
  'data:text/javascript,' +
    encodeURIComponent(`
const BANNED = /^(harfbuzzjs|polygon-clipping|svg-path-properties|@resvg\\/resvg-js|node:fs|fs)$/;
export async function resolve(spec, ctx, next) {
  if (BANNED.test(spec)) throw new Error('blocked import: ' + spec);
  return next(spec, ctx);
}`),
);
