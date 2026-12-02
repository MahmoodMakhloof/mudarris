import js from '@eslint/js';
import nextPlugin from '@next/eslint-plugin-next';
import reactHooks from 'eslint-plugin-react-hooks';
import globals from 'globals';
import tseslint from 'typescript-eslint';

export default tseslint.config(
  { ignores: ['.next/**', 'node_modules/**', 'public/**', 'test-results/**', 'playwright-report/**', 'next-env.d.ts'] },
  js.configs.recommended,
  ...tseslint.configs.recommended,
  {
    files: ['**/*.{ts,tsx,mjs}'],
    languageOptions: { globals: { ...globals.browser, ...globals.node } },
    plugins: { '@next/next': nextPlugin, 'react-hooks': reactHooks },
    rules: {
      ...nextPlugin.configs.recommended.rules,
      ...nextPlugin.configs['core-web-vitals'].rules,
      ...reactHooks.configs.recommended.rules,
      '@typescript-eslint/no-unused-vars': ['error', { argsIgnorePattern: '^_', varsIgnorePattern: '^_' }],
      // HarfBuzz WASM (top-level await) + node:fs: server-only, imported by the OG renderer alone (Phase 0 note).
      'no-restricted-imports': [
        'error',
        { paths: [{ name: '@mudarris/brand/shape', message: 'Server-only (HarfBuzz WASM, node:fs): import it only from src/lib/og.ts.' }] },
      ],
    },
  },
  { files: ['src/lib/og.ts'], rules: { 'no-restricted-imports': 'off' } },
);
