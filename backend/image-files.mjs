// Which of the service's own modules would be missing from the cloud image. The image takes only
// what Dockerfile copies and .dockerignore lets through, so a module that server.mjs comes to
// load must be covered by both. Used before a deploy and by the tests.
import { access, readFile } from 'node:fs/promises';
import path from 'node:path';

/** The modules server.mjs loads, following every `from './x.mjs'` and `import('./x.mjs')`. */
export async function serviceModules(folder) {
  const loaded = new Set();
  const follow = async file => {
    if (loaded.has(file)) return;
    loaded.add(file);
    const text = await readFile(path.join(folder, file), 'utf8');
    for (const m of text.matchAll(/(?:from|import\()\s*'\.\/([\w./-]+\.mjs)'/g)) await follow(m[1]);
  };
  await follow('server.mjs');
  return [...loaded].sort();
}

/**
 * `folder` holds the modules (backend/). Dockerfile and .dockerignore are beside them here, and
 * one level up, at the root, in the deployment repository. Both name the modules as the
 * deployment repository has them: `backend/x.mjs`, or `backend/*.mjs` for all of them.
 */
export async function modulesNotInImage(folder) {
  const here = await access(path.join(folder, 'Dockerfile')).then(
    () => true,
    () => false,
  );
  const files = here ? folder : path.join(folder, '..');
  const copied = (await readFile(path.join(files, 'Dockerfile'), 'utf8'))
    .split(/\r?\n/)
    .filter(l => l.startsWith('COPY '))
    .flatMap(l => l.split(/\s+/));
  const allowed = (await readFile(path.join(files, '.dockerignore'), 'utf8')).split(/\r?\n/);
  // backend/*.mjs takes the modules of the folder itself, not of a folder inside it.
  const covered = (list, mark, f) =>
    list.includes(`${mark}backend/${f}`) || (!f.includes('/') && list.includes(`${mark}backend/*.mjs`));
  return (await serviceModules(folder)).filter(f => !covered(copied, '', f) || !covered(allowed, '!', f));
}
