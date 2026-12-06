import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const options = process.argv.slice(2);
if (options.length === 1 && options[0] === '--help') {
  console.log('Usage: node tests/integration/run.mjs [--coverage]');
  process.exit(0);
}
if (options.some(option => option !== '--coverage') || options.length > 1) {
  console.error('Usage: node tests/integration/run.mjs [--coverage]');
  process.exit(2);
}
const result = spawnSync(process.execPath, [
  fileURLToPath(new URL('../run.mjs', import.meta.url)),
  'integration',
  ...options,
], { stdio: 'inherit' });
if (result.error) console.error(result.error.message);
process.exit(result.status ?? 1);
