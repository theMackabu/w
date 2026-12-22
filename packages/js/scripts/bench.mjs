import { strictEqual } from 'node:assert';
import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';

const WARMUP_MS = 250;
const SAMPLE_BYTES = 3_000_000;
const ROUNDS = 11;

const paths = process.argv.slice(2);
if (!paths.length) paths.push(fileURLToPath(new URL('../dist/minify.mjs', import.meta.url)));

const minifiers = await Promise.all(paths.map(loadMinifier));
console.log(process.version, paths);

for (const workload of createWorkloads()) {
  if (workload.files.includes(undefined)) {
    console.warn(`Skipping ${workload.name}, source unavailable in this Node release`);
    continue;
  }

  benchmark(workload, minifiers);
}

async function loadMinifier(path) {
  const { minify } = await import(pathToFileURL(path));
  return minify;
}

function createWorkloads() {
  const sources = process.binding('natives');
  const names = ['path', 'url', 'events', 'assert', 'util', 'fs', 'buffer'];
  const library = names.map(name => sources[name]);
  const undici = sources['internal/deps/undici/undici'];
  const loader = readFileSync(new URL('../src/loader.mjs', import.meta.url), 'utf8');

  const generated = Array.from({ length: 2000 }, (_, index) =>
    `function compute${index}(value, options) { const scale = options.scale || 2; ` +
    `return value > 0 ? value * scale + ${index} : 0; }\n`
  ).join('');

  const declarations = Array.from({ length: 5000 }, (_, index) =>
    `let name${index}=${index};`
  ).join('');

  return [
    { name: 'loader', files: [loader] },
    { name: 'library', files: library },
    { name: 'undici', files: [undici] },
    { name: 'generated', files: [generated] },
    {
      name: 'undici (no transforms)',
      files: [undici],
      options: { compress: false, mangle: false }
    },
    { name: 'declarations', files: [declarations], iterations: 1 }
  ];
}

function benchmark({ name, files, options, iterations }, minifiers) {
  const bytes = files.reduce((sum, file) => sum + Buffer.byteLength(file), 0);
  const count = iterations ?? Math.ceil(SAMPLE_BYTES / bytes);
  const expected = files.map(file => minifiers[0](file, options));

  const jobs = minifiers.map(minify => {
    files.forEach((file, index) => {
      strictEqual(minify(file, options), expected[index]);
    });

    return () => {
      for (const file of files) minify(file, options);
    };
  });

  for (const job of jobs) {
    const end = performance.now() + WARMUP_MS;
    do {
      job();
    } while (performance.now() < end);
  }

  const times = measure(jobs, count);
  const results = times.map(time => formatResult(bytes, time, times[0]));
  console.log(name, bytes, results.join(' | '));
}

function measure(jobs, count) {
  const samples = jobs.map(() => []);

  for (let round = 0; round < ROUNDS; round++) {
    for (let i = 0; i < jobs.length; i++) {
      const index = (round + i) % jobs.length;
      const job = jobs[index];
      const start = performance.now();

      for (let run = 0; run < count; run++) job();
      samples[index].push((performance.now() - start) / count);
    }
  }

  return samples.map(median);
}

function median(samples) {
  samples.sort((a, b) => a - b);
  return samples[Math.floor(samples.length / 2)];
}

function formatResult(bytes, time, baseline) {
  const throughput = bytes / time / 1000;
  const speedup = baseline / time;
  return `${time.toFixed(4)} ms, ${throughput.toFixed(1)} MB/s, ${speedup.toFixed(2)}x`;
}
