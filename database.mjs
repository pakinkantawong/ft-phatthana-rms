// Makes the PostgreSQL connection pool from DATABASE_URL (TLS required anywhere but this computer).
import pg from 'pg';
import 'dotenv/config';

export function databaseConfig(env = process.env) {
  if (!env.DATABASE_URL) throw new Error('DATABASE_URL is required');
  let url;
  try {
    url = new URL(env.DATABASE_URL);
  } catch {
    throw new Error('DATABASE_URL must be a PostgreSQL URL');
  }
  if (!['postgres:', 'postgresql:'].includes(url.protocol))
    throw new Error('DATABASE_URL must use PostgreSQL');
  const local = ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname);
  if (env.REQUIRE_CLOUD === 'true' && local) throw new Error('Cloud mode cannot use a local database');
  if (!url.username || !url.password || url.pathname.length < 2)
    throw new Error('Database credentials and database name are required');
  if (!local) {
    // Avoid URL SSL options overriding the verified TLS configuration.
    for (const key of ['sslmode', 'sslcert', 'sslkey', 'sslrootcert', 'uselibpqcompat', 'ssl'])
      url.searchParams.delete(key);
  }
  return {
    connectionString: url.toString(),
    ...(local ? {} : { ssl: { rejectUnauthorized: true }, enableChannelBinding: true }),
    max: 5,
    connectionTimeoutMillis: 15000,
    idleTimeoutMillis: 30000,
    statement_timeout: 15000,
    application_name: 'ft-rms',
  };
}
export function createPool(env = process.env) {
  const pool = new pg.Pool(databaseConfig(env));
  pool.on('error', error => console.error('Database connection error:', error.code ?? 'UNKNOWN'));
  return pool;
}
