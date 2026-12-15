/**
 * Creates a platform admin. Usage (in the api container):
 *
 *   ADMIN_PASSWORD='…' node dist/admin/create-admin.js you@example.com
 *
 * Reads DATABASE_URL and CODE_ENC_KEY from the environment and the password from ADMIN_PASSWORD (at least
 * 14 chars; never an argument, so it stays out of `ps` and shell history). On success it prints exactly two
 * lines: `created <email>` and the otpauth:// provisioning URI (shown this once; scan it into an
 * authenticator app). Exits 1 on any error, including an email that already exists. Never prints the password.
 */
import { randomBytes } from 'node:crypto';
import { config as loadDotenv } from 'dotenv';
import { z } from 'zod';
import { hashPassword } from '../auth/passwords';
import { newId } from '../common/ids';
import { createKysely } from '../db/kysely';
import { encryptTotpSecret, otpauthUri, TOTP_SECRET_BYTES } from './totp';

export const ADMIN_PASSWORD_MIN = 14;

const envSchema = z.object({
  DATABASE_URL: z.string().min(1, 'DATABASE_URL is required'),
  CODE_ENC_KEY: z
    .string({ error: 'CODE_ENC_KEY is required' })
    .refine((v) => Buffer.from(v, 'base64').length === 32, 'CODE_ENC_KEY must be base64 of 32 bytes'),
  ADMIN_PASSWORD: z
    .string({ error: 'ADMIN_PASSWORD is required' })
    .min(ADMIN_PASSWORD_MIN, `ADMIN_PASSWORD must be at least ${ADMIN_PASSWORD_MIN} chars`),
});
const emailSchema = z.email().max(320);

export interface CliIo {
  out: (line: string) => void;
  err: (line: string) => void;
}

const isUniqueViolation = (e: unknown) => (e as { code?: string })?.code === '23505';

/** The CLI body, testable without a process: returns the exit code. */
export async function runCreateAdmin(args: string[], source: NodeJS.ProcessEnv, io: CliIo): Promise<number> {
  if (args.length !== 1) {
    io.err('usage: ADMIN_PASSWORD=… node dist/admin/create-admin.js <email>');
    return 1;
  }
  const email = args[0].trim();
  if (!emailSchema.safeParse(email).success) {
    io.err('invalid email');
    return 1;
  }
  const parsed = envSchema.safeParse(source);
  if (!parsed.success) {
    // Issue messages only: never echo a received value (the password).
    io.err(parsed.error.issues.map((i) => i.message).join('; '));
    return 1;
  }
  const env = parsed.data;
  const db = createKysely(env.DATABASE_URL, 1);
  try {
    const exists = await db.selectFrom('platform_admins').select('id').where('email', '=', email).executeTakeFirst();
    if (exists) {
      io.err(`admin ${email} already exists`);
      return 1;
    }
    const secret = randomBytes(TOTP_SECRET_BYTES);
    try {
      await db
        .insertInto('platform_admins')
        .values({
          id: newId(),
          email,
          password_hash: await hashPassword(env.ADMIN_PASSWORD),
          totp_secret_enc: encryptTotpSecret(secret, env.CODE_ENC_KEY),
        })
        .execute();
    } catch (e) {
      if (isUniqueViolation(e)) {
        io.err(`admin ${email} already exists`);
        return 1;
      }
      throw e;
    }
    io.out(`created ${email}`);
    io.out(otpauthUri(email, secret));
    return 0;
  } catch (e) {
    io.err(`create-admin failed: ${(e as Error)?.message ?? 'unknown error'}`);
    return 1;
  } finally {
    await db.destroy();
  }
}

if (require.main === module) {
  loadDotenv({ quiet: true });
  void runCreateAdmin(process.argv.slice(2), process.env, {
    out: (l) => process.stdout.write(`${l}\n`),
    err: (l) => process.stderr.write(`${l}\n`),
  }).then((code) => {
    process.exitCode = code;
  });
}
