// Which of the service's own modules are not named in the files the cloud image is built from.
// The image takes only what Dockerfile copies and .dockerignore lets through, so a module that
// server.mjs comes to load must be in both. Used before a deploy and by the tests.
import { readFile } from 'node:fs/promises';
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

export async function modulesNotInImage(folder) {
  const copied = (await readFile(path.join(folder, 'Dockerfile'), 'utf8')).split(/\s+/);
  const allowed = (await readFile(path.join(folder, '.dockerignore'), 'utf8')).split(/\r?\n/);
  return (await serviceModules(folder)).filter(f => !copied.includes(f) || !allowed.includes(`!${f}`));
}
