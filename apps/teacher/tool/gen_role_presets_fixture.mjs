// Builds test/fixtures/role_presets.json from the API's own sources (ruling P3-26f):
// apps/api/src/permissions/permission.enum.ts and role-presets.ts. Node cannot import those
// files directly (TypeScript enums, extensionless imports), so this reads them as text.
// The drift test test/features/staff/role_presets_drift_test.dart compares the Dart presets
// with the result. Run from apps/teacher:
//   node tool/gen_role_presets_fixture.mjs
// It exits non-zero (and writes nothing) when the sources no longer have the shape the
// Dart presets were written against: exactly the roles supervisor, cashier and assistant,
// with the token counts below. Test overrides: PRESETS_SRC_DIR (source directory) and
// PRESETS_OUT (output file).
import { readFileSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const srcDir = process.env.PRESETS_SRC_DIR
  ? pathToFileURL(resolve(process.env.PRESETS_SRC_DIR) + '/')
  : new URL('../../api/src/permissions/', import.meta.url);
const outFile = process.env.PRESETS_OUT
  ? pathToFileURL(resolve(process.env.PRESETS_OUT))
  : new URL('../test/fixtures/role_presets.json', import.meta.url);

const EXPECTED_ROLES = ['supervisor', 'cashier', 'assistant'];
// Tokens per role in role-presets.ts: `...ALL_PERMISSIONS` is one token.
const EXPECTED_TOKENS = { supervisor: 1, cashier: 11, assistant: 11 };
const EXPECTED_PERMISSIONS = 24;

function fail(message) {
  console.error(`gen_role_presets_fixture: ${message}`);
  process.exit(1);
}

const src = (f) => readFileSync(new URL(f, srcDir), 'utf8');
const enumMatch = /export enum Permission \{([\s\S]*?)\n\}/.exec(src('permission.enum.ts'));
if (!enumMatch) fail('Permission enum not found');
const byName = Object.fromEntries([...enumMatch[1].matchAll(/(\w+)\s*=\s*'(\w+)'/g)].map((m) => [m[1], m[2]]));
const permissions = Object.values(byName);
if (permissions.length !== EXPECTED_PERMISSIONS) {
  fail(`expected ${EXPECTED_PERMISSIONS} permissions, found ${permissions.length}`);
}

const presetsMatch = /ROLE_PRESETS[^=]*=\s*\{([\s\S]*?)\n\};/.exec(src('role-presets.ts'));
if (!presetsMatch) fail('ROLE_PRESETS not found');
const presets = {};
const tokens = {};
for (const m of presetsMatch[1].matchAll(/(\w+):\s*\[([\s\S]*?)\],?\s*(?=\n\s*\w+:|\s*$)/g)) {
  const spread = m[2].includes('...ALL_PERMISSIONS');
  const names = [...m[2].matchAll(/P\.(\w+)/g)].map((p) => p[1]);
  tokens[m[1]] = spread ? 1 : names.length;
  presets[m[1]] = spread
    ? permissions
    : names.map((n) => {
        if (!(n in byName)) fail(`unknown permission ${n}`);
        return byName[n];
      });
}
const keys = Object.keys(presets);
if (keys.length !== EXPECTED_ROLES.length || !EXPECTED_ROLES.every((k) => keys.includes(k))) {
  fail(`expected exactly the roles ${EXPECTED_ROLES.join(', ')}, found ${keys.join(', ') || 'none'}`);
}
for (const role of EXPECTED_ROLES) {
  if (tokens[role] !== EXPECTED_TOKENS[role]) {
    fail(`role ${role} has ${tokens[role]} tokens, expected ${EXPECTED_TOKENS[role]}`);
  }
}

writeFileSync(outFile, JSON.stringify({ permissions, presets }, null, 2) + '\n');
