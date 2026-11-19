// Command-line inference tool: reads a model and inputs, prints predictions.
#include "nn.hpp"

#include <iostream>
#include <string>

int main(int argc, char** argv) {
  if (argc != 3) {
    std::cerr << "usage: infer <model.json> <inputs.json>\n";
    return 2;
  }
  try {
    const nsnn::Model model = nsnn::loadModelFile(argv[1]);
    const nsnn::Matrix inputs = nsnn::readInputsFile(argv[2]);
    const nsnn::Matrix output = nsnn::predict(model, inputs);
    for (const auto& row : output) {
      for (std::size_t j = 0; j < row.size(); ++j) {
        if (j > 0) std::cout << ' ';
        std::cout.setf(std::ios::fixed);
        std::cout.precision(8);
        std::cout << row[j];
      }
      std::cout << '\n';
    }
    return 0;
  } catch (const std::exception& error) {
    std::cerr << "infer: " << error.what() << '\n';
    return 1;
  }
}
