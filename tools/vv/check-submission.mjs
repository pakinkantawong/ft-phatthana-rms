import { existsSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const root = fileURLToPath(new URL('../../', import.meta.url));
const required = [
  'docs/srs/proposal.pdf', 'docs/srs/proposal.docx',
  'docs/srs/SRS-T02.docx', 'docs/srs/SRS-T02.pdf',
  'docs/vv/cp2/master-test-plan.md',
  'docs/vv/cp3/test-design-specification.md',
  'docs/vv/test-cases/requirements-cases.md',
  'docs/vv/test-cases/acceptance-state-cases.md',
  'tests/integration/run.mjs',
  'docs/vv/cp4/test-execution-report.md',
  'docs/vv/cp5/test-completion-report.md',
];
let failed = false;
for (const file of required) {
  if (!existsSync(path.join(root, file))) {
    console.error(`Missing submission artifact: ${file}`);
    failed = true;
  }
}
const headings = [...readFileSync(path.join(root, 'README.md'), 'utf8').matchAll(/^## (\d+)\./gm)]
  .map(match => Number(match[1]));
if (headings.join(',') !== '1,2,3,4,5') {
  console.error('Root README must retain numbered template headings 1–5.');
  failed = true;
}
if (failed) process.exit(1);
console.log(`Submission structure checked: ${required.length} artifacts and README headings. Content approval and human reviews are separate.`);
