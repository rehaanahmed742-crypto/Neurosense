#!/usr/bin/env node
// Command-line inference tool: reads a model and inputs, prints predictions.
import { loadModelFile, predict, readInputsFile } from '../src/index.js';

const [modelPath, inputsPath] = process.argv.slice(2);
if (!modelPath || !inputsPath) {
  console.error('usage: infer.js <model.json> <inputs.json>');
  process.exit(2);
}
try {
  const model = loadModelFile(modelPath);
  const inputs = readInputsFile(inputsPath);
  for (const row of predict(model, inputs)) {
    console.log(row.map((value) => value.toFixed(8)).join(' '));
  }
} catch (error) {
  console.error(`infer.js: ${error.message}`);
  process.exit(1);
}
