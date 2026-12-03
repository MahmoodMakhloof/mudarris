// Builds test/fixtures/role_presets.json from the API's own sources (ruling P3-26f):
// apps/api/src/permissions/permission.enum.ts and role-presets.ts. Node cannot import those
// files directly (TypeScript enums, extensionless imports), so this reads them as text.
// The drift test test/features/staff/role_presets_drift_test.dart compares the Dart presets
// with the result. Run from apps/teacher:
//   node tool/gen_role_presets_fixture.mjs
import { readFileSync, writeFileSync } from 'node:fs';

const src = (f) => readFileSync(new URL(`../../api/src/permissions/${f}`, import.meta.url), 'utf8');
const enumBody = /export enum Permission \{([\s\S]*?)\n\}/.exec(src('permission.enum.ts'))[1];
const byName = Object.fromEntries([...enumBody.matchAll(/(\w+)\s*=\s*'(\w+)'/g)].map((m) => [m[1], m[2]]));
const permissions = Object.values(byName);

const presetsBody = /ROLE_PRESETS[^=]*=\s*\{([\s\S]*?)\n\};/.exec(src('role-presets.ts'))[1];
const presets = {};
for (const m of presetsBody.matchAll(/(\w+):\s*\[([\s\S]*?)\],?\s*(?=\n\s*\w+:|\s*$)/g)) {
  presets[m[1]] = m[2].includes('...ALL_PERMISSIONS')
    ? permissions
    : [...m[2].matchAll(/P\.(\w+)/g)].map((p) => {
        if (!(p[1] in byName)) throw new Error(`unknown permission ${p[1]}`);
        return byName[p[1]];
      });
}
if (Object.keys(presets).length !== 3) throw new Error('expected 3 presets');

writeFileSync(
  new URL('../test/fixtures/role_presets.json', import.meta.url),
  JSON.stringify({ permissions, presets }, null, 2) + '\n',
);
