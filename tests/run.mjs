import { spawnSync } from 'node:child_process';
import { mkdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const root = new URL('../', import.meta.url);
const suites = {
  unit: ['test/database-config.test.mjs', 'test/omise.test.mjs'],
  integration: [
    'test/api.test.mjs',
    'test/operations.test.mjs',
    'test/webhook-proxy.test.mjs',
  ],
};
const [suite, ...options] = process.argv.slice(2);
if (!Object.hasOwn(suites, suite) || options.some(option => option !== '--coverage')) {
  console.error('Usage: node tests/run.mjs <unit|integration> [--coverage]');
  process.exit(2);
}
const args = ['--test', '--test-concurrency=1'];
if (options.includes('--coverage')) {
  mkdirSync(new URL('docs/vv/cp3/', root), { recursive: true });
  args.push('--experimental-test-coverage', '--test-reporter=spec',
    '--test-reporter-destination=stdout', '--test-reporter=lcov',
    `--test-reporter-destination=${fileURLToPath(new URL(`docs/vv/cp3/backend-${suite}.lcov`, root))}`);
}
const result = spawnSync(process.execPath, [...args, ...suites[suite]], {
  cwd: fileURLToPath(root), stdio: 'inherit',
});
if (result.error) console.error(result.error.message);
process.exit(result.status ?? 1);
