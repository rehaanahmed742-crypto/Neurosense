#pragma once

#include <string>
#include <vector>

#include "json.hpp"

namespace nsnn {

using Matrix = std::vector<std::vector<double>>;
using Vector = std::vector<double>;

struct Dense {
  int units = 0;
  std::string activation;
  Matrix weights;
  Vector biases;
};

struct Model {
  int formatVersion = 0;
  std::string modelVersion;
  std::string name;
  int inputSize = 0;
  std::vector<Dense> layers;
  std::string outputActivation;
  std::vector<std::string> labels;
  Vector mean;
  Vector standardDeviation;
};

// Load a model from the shared versioned JSON format.
Model loadModel(const nsjson::Value& root);
Model loadModelFile(const std::string& path);

// Forward inference. Inputs are raw features; normalization is applied here.
Matrix predict(const Model& model, const Matrix& inputs);

// Labels for each row, or numeric indices when the model has no labels.
std::vector<std::string> predictLabels(const Model& model, const Matrix& inputs);

// Read an inputs JSON document containing an "inputs" array.
Matrix readInputs(const nsjson::Value& root);
Matrix readInputsFile(const std::string& path);

}  // namespace nsnn
