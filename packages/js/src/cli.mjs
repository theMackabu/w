import { minify } from './loader.mjs';

if (await isMainModule()) {
  await runCli(process.argv.slice(2));
}

async function isMainModule() {
  const entry = globalThis.process?.argv?.[1];
  if (!entry) return false;

  const { pathToFileURL } = await import('node:url');
  const { realpathSync } = await import('node:fs');
  return import.meta.url === pathToFileURL(realpathSync(entry)).href;
}

async function runCli(args) {
  const files = args.filter(arg => !arg.startsWith('--'));
  if (!files.length) {
    console.log(
      'usage: node minify.mjs <files...> [--no-mangle] [--no-compress] [--no-license] [--toplevel]'
    );
    return;
  }

  const { readFileSync, writeFileSync } = await import('node:fs');
  const options = {
    mangle: !args.includes('--no-mangle'),
    compress: !args.includes('--no-compress'),
    license: !args.includes('--no-license'),
    toplevel: args.includes('--toplevel')
  };

  for (const file of files) {
    try {
      const source = readFileSync(file, 'utf8');
      const output = minify(source, options);
      const destination = file.replace(/(\.[cm]?js)?$/, '.min$1');

      writeFileSync(destination, output);
      console.log(`${destination}  ${source.length} -> ${output.length} chars`);
    } catch (error) {
      console.error(`${file}: ${error.message}`);
      process.exitCode = 1;
    }
  }
}
