/**
 * NeuroSense X JavaScript inference engine.
 *
 * Reads the same versioned JSON model as the Python and C++ engines and
 * produces numerically equivalent predictions. No external dependencies.
 */

import { readFileSync } from 'node:fs';

export const FORMAT_VERSION = 1;

function activate(name, z) {
  switch (name) {
    case 'relu':
      return z > 0 ? z : 0;
    case 'sigmoid':
      return z >= 0 ? 1 / (1 + Math.exp(-z)) : Math.exp(z) / (1 + Math.exp(z));
    case 'tanh':
      return Math.tanh(z);
    case 'linear':
      return z;
    default:
      throw new Error(`unsupported activation: ${name}`);
  }
}

function applyActivation(name, z) {
  if (name === 'softmax') {
    return z.map((row) => {
      const max = Math.max(...row);
      const exps = row.map((value) => Math.exp(value - max));
      const total = exps.reduce((sum, value) => sum + value, 0);
      return exps.map((value) => value / total);
    });
  }
  return z.map((row) => row.map((value) => activate(name, value)));
}

function matmul(a, b) {
  if (a.length === 0 || b.length === 0) return [];
  const cols = b[0].length;
  const result = Array.from({ length: a.length }, () => Array(cols).fill(0));
  for (let i = 0; i < a.length; i += 1) {
    for (let k = 0; k < b.length; k += 1) {
      const value = a[i][k];
      for (let j = 0; j < cols; j += 1) result[i][j] += value * b[k][j];
    }
  }
  return result;
}

/** Load a model from the shared versioned JSON format (parsed object). */
export function loadModel(root) {
  if (!root || typeof root !== 'object') throw new Error('model root must be an object');
  if (root.format_version !== FORMAT_VERSION) {
    throw new Error(`unsupported format_version: ${root.format_version}`);
  }
  const input = root.input ?? {};
  const normalization = input.normalization ?? {};
  return {
    formatVersion: root.format_version,
    modelVersion: root.model_version,
    name: root.name,
    inputSize: input.size,
    layers: (root.layers ?? []).map((layer) => ({
      units: layer.units,
      activation: layer.activation,
      weights: layer.weights,
      biases: layer.biases,
    })),
    outputActivation: root.output?.activation ?? root.layers?.at(-1)?.activation ?? 'linear',
    labels: root.output?.labels ?? [],
    mean: normalization.mean ?? [],
    standardDeviation: normalization.std ?? [],
  };
}

export function loadModelFile(path) {
  return loadModel(JSON.parse(readFileSync(path, 'utf8')));
}

/** Forward inference. Normalization is applied here, as in Python and C++. */
export function predict(model, inputs) {
  if (!model.layers.length) throw new Error('model has no layers');
  let current = inputs.map((row) => [...row]);
  if (model.mean.length && model.standardDeviation.length) {
    current = current.map((row) => {
      if (row.length !== model.mean.length) throw new Error('input size mismatch');
      return row.map((value, j) => (value - model.mean[j]) / model.standardDeviation[j]);
    });
  }
  for (const layer of model.layers) {
    let z = matmul(current, layer.weights);
    z = z.map((row) => row.map((value, j) => value + layer.biases[j]));
    current = applyActivation(layer.activation, z);
  }
  return current;
}

export function predictLabels(model, inputs) {
  return predict(model, inputs).map((row) => {
    const best = row.indexOf(Math.max(...row));
    return best < model.labels.length ? model.labels[best] : String(best);
  });
}

export function readInputs(root) {
  return root.inputs;
}

export function readInputsFile(path) {
  return readInputs(JSON.parse(readFileSync(path, 'utf8')));
}
