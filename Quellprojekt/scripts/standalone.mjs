import { readFile, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';

const root = resolve('dist');
let html = await readFile(resolve(root, 'index.html'), 'utf8');
for (const match of html.matchAll(/<link rel="stylesheet"[^>]* href="\/([^"]+)">/g)) {
  const css = await readFile(resolve(root, match[1]), 'utf8');
  html = html.replace(match[0], () => '<style>' + css + '</style>');
}
for (const match of html.matchAll(/<script type="module"[^>]* src="\/([^"]+)"><\/script>/g)) {
  const js = await readFile(resolve(root, match[1]), 'utf8');
  html = html.replace(match[0], () => '<script type="module">' + js.replace(/<\/script/gi, '<\\/script') + '</script>');
}
await writeFile(resolve(process.argv[2] ?? 'BGM-Toolbox-starten.html'), html, 'utf8');
