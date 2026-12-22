import binaryen from 'binaryen';
import { parse } from './parse.mjs';
import { transpile } from './emit.mjs';

export function compile(sources, { debug = false, names = false } = {}) {
  const declarations = sources.flatMap(({ file, text }) => parse(file, text));
  const result = transpile(declarations);
  const module = binaryen.parseText(result.wat);
  const { Features } = binaryen;
  const debugInfo = binaryen.getDebugInfo();
  const optimizeLevel = binaryen.getOptimizeLevel();
  const shrinkLevel = binaryen.getShrinkLevel();

  try {
    module.setFeatures(
      Features.MVP |
      Features.BulkMemory |
      (Features.BulkMemoryOpt ?? 0) |
      Features.SignExt |
      Features.MutableGlobals |
      Features.NontrappingFPToInt
    );

    if (!module.validate()) throw new Error('Invalid WebAssembly module');
    binaryen.setDebugInfo(names);
    if (!debug) {
      binaryen.setOptimizeLevel(3);
      binaryen.setShrinkLevel(0);
      module.optimize();
    }

    return { ...result, binary: module.emitBinary() };
  } finally {
    binaryen.setDebugInfo(debugInfo);
    binaryen.setOptimizeLevel(optimizeLevel);
    binaryen.setShrinkLevel(shrinkLevel);
    module.dispose();
  }
}
