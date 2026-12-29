import { readdirSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const root = fileURLToPath(new URL('../../', import.meta.url));
const folders = ['backend', 'backend/scripts', 'tests', 'tests/unit', 'tests/integration', 'tools/vv'];
let checked = 0;
for (const folder of folders) {
  for (const name of readdirSync(path.join(root, folder)).sort()) {
    if (!name.endsWith('.mjs')) continue;
    const file = path.join(root, folder, name);
    const result = spawnSync(process.execPath, ['--check', file], { stdio: 'inherit' });
    if (result.error) throw result.error;
    if (result.status !== 0) process.exit(result.status ?? 1);
    checked++;
  }
}
console.log(`Syntax checked ${checked} JavaScript modules.`);
