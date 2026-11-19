#include "nn.hpp"

#include <algorithm>
#include <cmath>
#include <fstream>
#include <iterator>
#include <sstream>
#include <stdexcept>

namespace nsnn {
namespace {

double activate(const std::string& name, double z) {
  if (name == "relu") return z > 0.0 ? z : 0.0;
  if (name == "sigmoid") {
    if (z >= 0.0) return 1.0 / (1.0 + std::exp(-z));
    const double e = std::exp(z);
    return e / (1.0 + e);
  }
  if (name == "tanh") return std::tanh(z);
  if (name == "linear") return z;
  throw std::runtime_error("unsupported activation: " + name);
}

Matrix applyActivation(const std::string& name, const Matrix& z) {
  if (name == "softmax") {
    Matrix result = z;
    for (auto& row : result) {
      if (row.empty()) continue;
      const double maximum = *std::max_element(row.begin(), row.end());
      double total = 0.0;
      for (double& value : row) {
        value = std::exp(value - maximum);
        total += value;
      }
      for (double& value : row) value /= total;
    }
    return result;
  }
  Matrix result = z;
  for (auto& row : result) {
    for (double& value : row) value = activate(name, value);
  }
  return result;
}

Matrix matmul(const Matrix& a, const Matrix& b) {
  if (a.empty() || b.empty()) return {};
  const std::size_t rows = a.size();
  const std::size_t inner = b.size();
  const std::size_t cols = b[0].size();
  Matrix result(rows, Vector(cols, 0.0));
  for (std::size_t i = 0; i < rows; ++i) {
    for (std::size_t k = 0; k < inner; ++k) {
      const double value = a[i][k];
      for (std::size_t j = 0; j < cols; ++j) result[i][j] += value * b[k][j];
    }
  }
  return result;
}

std::string readFile(const std::string& path) {
  std::ifstream stream(path);
  if (!stream) throw std::runtime_error("cannot open file: " + path);
  std::ostringstream buffer;
  buffer << stream.rdbuf();
  return buffer.str();
}

Vector optionalVector(const nsjson::Value& value) {
  if (!value.isArray()) return {};
  return value.asNumberArray();
}

}  // namespace

Model loadModel(const nsjson::Value& root) {
  if (!root.isObject()) throw std::runtime_error("model root must be an object");
  const int version = root["format_version"].asInt();
  if (version != 1) throw std::runtime_error("unsupported format_version");

  Model model;
  model.formatVersion = version;
  model.modelVersion = root["model_version"].asString();
  model.name = root["name"].asString();
  model.inputSize = root["input"]["size"].asInt();

  const auto& normalization = root["input"]["normalization"];
  model.mean = optionalVector(normalization["mean"]);
  model.standardDeviation = optionalVector(normalization["std"]);

  for (const auto& layerValue : root["layers"].items) {
    Dense layer;
    layer.units = layerValue["units"].asInt();
    layer.activation = layerValue["activation"].asString();
    for (const auto& row : layerValue["weights"].items) {
      layer.weights.push_back(row.asNumberArray());
    }
    layer.biases = layerValue["biases"].asNumberArray();
    model.layers.push_back(layer);
  }

  model.outputActivation = root["output"]["activation"].asString();
  if (model.outputActivation.empty() && !model.layers.empty()) {
    model.outputActivation = model.layers.back().activation;
  }
  for (const auto& label : root["output"]["labels"].items) {
    model.labels.push_back(label.asString());
  }
  return model;
}

Model loadModelFile(const std::string& path) { return loadModel(nsjson::parse(readFile(path))); }

Matrix predict(const Model& model, const Matrix& inputs) {
  if (model.layers.empty()) throw std::runtime_error("model has no layers");
  Matrix current = inputs;
  if (!model.mean.empty() && !model.standardDeviation.empty()) {
    for (auto& row : current) {
      if (row.size() != model.mean.size()) throw std::runtime_error("input size mismatch");
      for (std::size_t j = 0; j < row.size(); ++j) {
        row[j] = (row[j] - model.mean[j]) / model.standardDeviation[j];
      }
    }
  }

  for (const Dense& layer : model.layers) {
    Matrix z = matmul(current, layer.weights);
    for (auto& row : z) {
      if (row.size() != layer.biases.size()) throw std::runtime_error("bias size mismatch");
      for (std::size_t j = 0; j < row.size(); ++j) row[j] += layer.biases[j];
    }
    current = applyActivation(layer.activation, z);
  }
  return current;
}

std::vector<std::string> predictLabels(const Model& model, const Matrix& inputs) {
  const Matrix output = predict(model, inputs);
  std::vector<std::string> result;
  for (const auto& row : output) {
    const std::size_t best = static_cast<std::size_t>(
        std::max_element(row.begin(), row.end()) - row.begin());
    if (best < model.labels.size()) result.push_back(model.labels[best]);
    else result.push_back(std::to_string(best));
  }
  return result;
}

Matrix readInputs(const nsjson::Value& root) {
  Matrix inputs;
  for (const auto& row : root["inputs"].items) inputs.push_back(row.asNumberArray());
  return inputs;
}

Matrix readInputsFile(const std::string& path) { return readInputs(nsjson::parse(readFile(path))); }

}  // namespace nsnn
