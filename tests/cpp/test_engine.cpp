// Standalone C++ engine tests. No test framework dependency.
#include "nn.hpp"

#include <cmath>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <iterator>
#include <string>

namespace {

int failures = 0;

void check(bool condition, const std::string& message) {
  if (condition) {
    std::cout << "  ok   " << message << '\n';
  } else {
    std::cout << "  FAIL " << message << '\n';
    ++failures;
  }
}

void close(double actual, double expected, double tolerance, const std::string& message) {
  check(std::abs(actual - expected) <= tolerance,
        message + " (got " + std::to_string(actual) + ", expected " +
            std::to_string(expected) + ")");
}

std::string fixture(const std::string& name) {
  return std::string(NS_FIXTURES_DIR) + "/" + name;
}

nsnn::Model manualModel() {
  nsjson::Value root;
  root.type = nsjson::Value::Type::Object;
  root.members["format_version"].number = 1;
  root.members["format_version"].type = nsjson::Value::Type::Number;
  root.members["model_version"].text = "manual-0001";
  root.members["model_version"].type = nsjson::Value::Type::String;
  root.members["name"].text = "manual";
  root.members["name"].type = nsjson::Value::Type::String;
  root.members["input"].type = nsjson::Value::Type::Object;
  root.members["input"].members["size"].number = 2;
  root.members["input"].members["size"].type = nsjson::Value::Type::Number;

  nsjson::Value hidden;
  hidden.type = nsjson::Value::Type::Object;
  hidden.members["units"].number = 2;
  hidden.members["units"].type = nsjson::Value::Type::Number;
  hidden.members["activation"].text = "relu";
  hidden.members["activation"].type = nsjson::Value::Type::String;
  hidden.members["weights"].type = nsjson::Value::Type::Array;
  const std::vector<std::vector<double>> hiddenWeights = {{0.5, -0.5}, {-0.3, 0.8}};
  for (const auto& row : hiddenWeights) {
    nsjson::Value jsonRow;
    jsonRow.type = nsjson::Value::Type::Array;
    for (double value : row) {
      nsjson::Value item;
      item.type = nsjson::Value::Type::Number;
      item.number = value;
      jsonRow.items.push_back(item);
    }
    hidden.members["weights"].items.push_back(jsonRow);
  }
  hidden.members["biases"].type = nsjson::Value::Type::Array;
  for (double value : {0.1, -0.2}) {
    nsjson::Value item;
    item.type = nsjson::Value::Type::Number;
    item.number = value;
    hidden.members["biases"].items.push_back(item);
  }

  nsjson::Value output;
  output.type = nsjson::Value::Type::Object;
  output.members["units"].number = 1;
  output.members["units"].type = nsjson::Value::Type::Number;
  output.members["activation"].text = "sigmoid";
  output.members["activation"].type = nsjson::Value::Type::String;
  output.members["weights"].type = nsjson::Value::Type::Array;
  const std::vector<std::vector<double>> outputWeights = {{0.7}, {-0.2}};
  for (const auto& row : outputWeights) {
    nsjson::Value jsonRow;
    jsonRow.type = nsjson::Value::Type::Array;
    for (double value : row) {
      nsjson::Value item;
      item.type = nsjson::Value::Type::Number;
      item.number = value;
      jsonRow.items.push_back(item);
    }
    output.members["weights"].items.push_back(jsonRow);
  }
  output.members["biases"].type = nsjson::Value::Type::Array;
  nsjson::Value bias;
  bias.type = nsjson::Value::Type::Number;
  bias.number = 0.05;
  output.members["biases"].items.push_back(bias);

  root.members["layers"].type = nsjson::Value::Type::Array;
  root.members["layers"].items.push_back(hidden);
  root.members["layers"].items.push_back(output);
  root.members["output"].type = nsjson::Value::Type::Object;
  root.members["output"]["activation"].text = "sigmoid";
  root.members["output"]["activation"].type = nsjson::Value::Type::String;
  return nsnn::loadModel(root);
}

}  // namespace

int main() {
  std::cout << "C++ engine tests\n";

  const nsnn::Model manual = manualModel();
  const nsnn::Matrix result = nsnn::predict(manual, {{1.0, 0.0}});
  const double expected = 1.0 / (1.0 + std::exp(-0.47));
  close(result[0][0], expected, 1e-10, "manual forward pass");

  const nsnn::Model parity = nsnn::loadModelFile(fixture("model_parity.json"));
  const nsnn::Matrix inputs = nsnn::readInputsFile(fixture("inputs_parity.json"));
  const nsjson::Value expectedRoot = nsjson::parse(
      [] {
        std::ifstream stream(fixture("expected_parity.json"));
        return std::string(std::istreambuf_iterator<char>(stream),
                           std::istreambuf_iterator<char>());
      }());
  const nsnn::Matrix output = nsnn::predict(parity, inputs);
  check(output.size() == 3, "parity fixture row count");
  for (std::size_t i = 0; i < output.size(); ++i) {
    double sum = 0.0;
    for (double value : output[i]) sum += value;
    close(sum, 1.0, 1e-9, "softmax row " + std::to_string(i) + " sums to one");
    for (std::size_t j = 0; j < output[i].size(); ++j) {
      close(output[i][j], expectedRoot["predictions"][i][j].asDouble(), 1e-9,
            "parity " + std::to_string(i) + "," + std::to_string(j));
    }
  }

  const auto labels = nsnn::predictLabels(parity, inputs);
  check(labels.size() == 3 && labels[0] == "class_a",
        "label decoding from shared manifest");

  bool threw = false;
  try {
    nsnn::loadModel(nsjson::parse("{\"format_version\":99}"));
  } catch (const std::runtime_error&) {
    threw = true;
  }
  check(threw, "rejects unsupported format version");

  std::cout << (failures == 0 ? "ALL C++ TESTS PASSED\n"
                              : std::to_string(failures) + " C++ TEST(S) FAILED\n");
  return failures == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
}
