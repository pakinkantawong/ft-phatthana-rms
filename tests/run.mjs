import { spawnSync } from 'node:child_process';
import { mkdirSync, readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const root = new URL('../', import.meta.url);
// Every *.test.mjs of a suite's folder runs: a new test file does not have to be named here.
const testsOf = suite => readdirSync(new URL(`${suite}/`, import.meta.url))
  .filter(name => name.endsWith('.test.mjs')).sort().map(name => `tests/${suite}/${name}`);
const suites = ['unit', 'integration'];
const [suite, ...options] = process.argv.slice(2);
if (!suites.includes(suite) || options.some(option => option !== '--coverage')) {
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
const result = spawnSync(process.execPath, [...args, ...testsOf(suite)], {
  cwd: fileURLToPath(root), stdio: 'inherit',
});
if (result.error) console.error(result.error.message);
process.exit(result.status ?? 1);
