/** Unit and cross-language parity tests for the JavaScript engine. */
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

import {
  loadModel,
  loadModelFile,
  predict,
  predictLabels,
  readInputsFile,
} from '../../engines/javascript/src/index.js';

const here = path.dirname(fileURLToPath(import.meta.url));
const fixture = (name) => path.resolve(here, '../fixtures', name);

test('manual forward pass matches a hand-computed sigmoid output', () => {
  const model = loadModel({
    format_version: 1,
    model_version: 'manual-0001',
    name: 'manual',
    input: { name: 'x', size: 2 },
    layers: [
      {
        type: 'dense',
        units: 2,
        activation: 'relu',
        weights: [[0.5, -0.5], [-0.3, 0.8]],
        biases: [0.1, -0.2],
      },
      {
        type: 'dense',
        units: 1,
        activation: 'sigmoid',
        weights: [[0.7], [-0.2]],
        biases: [0.05],
      },
    ],
    output: { activation: 'sigmoid', labels: [] },
  });
  const actual = predict(model, [[1, 0]])[0][0];
  assert.ok(Math.abs(actual - 1 / (1 + Math.exp(-0.47))) < 1e-10);
});

test('rejects an unsupported model format version', () => {
  assert.throws(() => loadModel({ format_version: 99 }), /unsupported format_version/);
});

test('matches the Python-generated parity fixture', () => {
  const model = loadModelFile(fixture('model_parity.json'));
  const inputs = readInputsFile(fixture('inputs_parity.json'));
  const expected = JSON.parse(readFileSync(fixture('expected_parity.json'), 'utf8')).predictions;
  const actual = predict(model, inputs);

  assert.equal(actual.length, 3);
  for (let i = 0; i < actual.length; i += 1) {
    assert.ok(Math.abs(actual[i].reduce((a, b) => a + b, 0) - 1) < 1e-9);
    for (let j = 0; j < actual[i].length; j += 1) {
      assert.ok(Math.abs(actual[i][j] - expected[i][j]) < 1e-9,
        `row ${i} col ${j}: ${actual[i][j]} vs ${expected[i][j]}`);
    }
  }
  assert.deepEqual(predictLabels(model, inputs), ['class_a', 'class_b', 'class_a']);
});
