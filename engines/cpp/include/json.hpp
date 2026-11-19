#pragma once

// Minimal JSON reader for the NeuroSense model format.
// Standard library only — no external dependency is required to build the
// C++ inference engine. Supports objects, arrays, strings, numbers, booleans
// and null, which is everything the shared model format uses.

#include <cctype>
#include <cstddef>
#include <map>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace nsjson {

class Value {
 public:
  enum class Type { Null, Bool, Number, String, Array, Object };

  Type type = Type::Null;
  bool boolean = false;
  double number = 0.0;
  std::string text;
  std::vector<Value> items;
  std::map<std::string, Value> members;

  bool isNull() const { return type == Type::Null; }
  bool isBool() const { return type == Type::Bool; }
  bool isNumber() const { return type == Type::Number; }
  bool isString() const { return type == Type::String; }
  bool isArray() const { return type == Type::Array; }
  bool isObject() const { return type == Type::Object; }

  Value& operator[](const std::string& key) { return members[key]; }

  const Value& operator[](const std::string& key) const {
    static const Value missing;
    auto it = members.find(key);
    return it == members.end() ? missing : it->second;
  }

  Value& operator[](std::size_t index) {
    if (index >= items.size()) items.resize(index + 1);
    return items[index];
  }

  const Value& operator[](std::size_t index) const {
    static const Value missing;
    return index < items.size() ? items[index] : missing;
  }

  bool has(const std::string& key) const { return members.count(key) != 0; }

  double asDouble() const {
    if (type != Type::Number) throw std::runtime_error("JSON value is not a number");
    return number;
  }

  int asInt() const { return static_cast<int>(asDouble()); }

  std::string asString() const {
    if (type != Type::String) throw std::runtime_error("JSON value is not a string");
    return text;
  }

  std::vector<double> asNumberArray() const {
    std::vector<double> result;
    result.reserve(items.size());
    for (const auto& item : items) result.push_back(item.asDouble());
    return result;
  }
};

class Parser {
 public:
  explicit Parser(const std::string& source) : source_(source) {}

  Value parse() {
    skipWhitespace();
    Value value = parseValue();
    skipWhitespace();
    if (position_ != source_.size()) fail("unexpected trailing characters");
    return value;
  }

 private:
  const std::string& source_;
  std::size_t position_ = 0;

  [[noreturn]] void fail(const std::string& message) const {
    throw std::runtime_error("JSON parse error at offset " +
                             std::to_string(position_) + ": " + message);
  }

  void skipWhitespace() {
    while (position_ < source_.size() &&
           std::isspace(static_cast<unsigned char>(source_[position_]))) {
      ++position_;
    }
  }

  char peek() const {
    if (position_ >= source_.size()) fail("unexpected end of input");
    return source_[position_];
  }

  void expect(char expected) {
    if (peek() != expected) fail(std::string("expected '") + expected + "'");
    ++position_;
  }

  Value parseValue() {
    skipWhitespace();
    const char c = peek();
    if (c == '{') return parseObject();
    if (c == '[') return parseArray();
    if (c == '"') {
      Value value;
      value.type = Value::Type::String;
      value.text = parseString();
      return value;
    }
    if (c == 't') return parseLiteral("true", Value::Type::Bool, true);
    if (c == 'f') return parseLiteral("false", Value::Type::Bool, false);
    if (c == 'n') return parseLiteral("null", Value::Type::Null, false);
    return parseNumber();
  }

  Value parseLiteral(const char* literal, Value::Type type, bool boolean) {
    const std::size_t length = std::string(literal).size();
    if (source_.compare(position_, length, literal) != 0) fail("invalid literal");
    position_ += length;
    Value value;
    value.type = type;
    value.boolean = boolean;
    return value;
  }

  Value parseNumber() {
    const std::size_t start = position_;
    if (peek() == '-') ++position_;
    while (position_ < source_.size() &&
           std::isdigit(static_cast<unsigned char>(source_[position_]))) {
      ++position_;
    }
    if (position_ < source_.size() && source_[position_] == '.') {
      ++position_;
      while (position_ < source_.size() &&
             std::isdigit(static_cast<unsigned char>(source_[position_]))) {
        ++position_;
      }
    }
    if (position_ < source_.size() && (source_[position_] == 'e' || source_[position_] == 'E')) {
      ++position_;
      if (position_ < source_.size() && (source_[position_] == '+' || source_[position_] == '-')) {
        ++position_;
      }
      while (position_ < source_.size() &&
             std::isdigit(static_cast<unsigned char>(source_[position_]))) {
        ++position_;
      }
    }
    if (start == position_) fail("expected number");
    Value value;
    value.type = Value::Type::Number;
    value.number = std::stod(source_.substr(start, position_ - start));
    return value;
  }

  static void appendUtf8(std::string& output, unsigned codepoint) {
    if (codepoint < 0x80) {
      output.push_back(static_cast<char>(codepoint));
    } else if (codepoint < 0x800) {
      output.push_back(static_cast<char>(0xC0 | (codepoint >> 6)));
      output.push_back(static_cast<char>(0x80 | (codepoint & 0x3F)));
    } else {
      output.push_back(static_cast<char>(0xE0 | (codepoint >> 12)));
      output.push_back(static_cast<char>(0x80 | ((codepoint >> 6) & 0x3F)));
      output.push_back(static_cast<char>(0x80 | (codepoint & 0x3F)));
    }
  }

  unsigned readHex4() {
    if (position_ + 4 > source_.size()) fail("incomplete unicode escape");
    unsigned value = 0;
    for (int i = 0; i < 4; ++i) {
      const char c = source_[position_++];
      value <<= 4;
      if (c >= '0' && c <= '9') value |= static_cast<unsigned>(c - '0');
      else if (c >= 'a' && c <= 'f') value |= static_cast<unsigned>(c - 'a' + 10);
      else if (c >= 'A' && c <= 'F') value |= static_cast<unsigned>(c - 'A' + 10);
      else fail("invalid unicode escape");
    }
    return value;
  }

  std::string parseString() {
    expect('"');
    std::string result;
    while (true) {
      const char c = peek();
      ++position_;
      if (c == '"') break;
      if (c != '\\') {
        result.push_back(c);
        continue;
      }
      const char escape = peek();
      ++position_;
      switch (escape) {
        case '"': result.push_back('"'); break;
        case '\\': result.push_back('\\'); break;
        case '/': result.push_back('/'); break;
        case 'b': result.push_back('\b'); break;
        case 'f': result.push_back('\f'); break;
        case 'n': result.push_back('\n'); break;
        case 'r': result.push_back('\r'); break;
        case 't': result.push_back('\t'); break;
        case 'u': appendUtf8(result, readHex4()); break;
        default: fail("invalid escape sequence");
      }
    }
    return result;
  }

  Value parseArray() {
    expect('[');
    Value array;
    array.type = Value::Type::Array;
    skipWhitespace();
    if (peek() == ']') {
      ++position_;
      return array;
    }
    while (true) {
      array.items.push_back(parseValue());
      skipWhitespace();
      const char c = peek();
      if (c == ']') {
        ++position_;
        break;
      }
      if (c != ',') fail("expected ',' or ']'");
      ++position_;
    }
    return array;
  }

  Value parseObject() {
    expect('{');
    Value object;
    object.type = Value::Type::Object;
    skipWhitespace();
    if (peek() == '}') {
      ++position_;
      return object;
    }
    while (true) {
      skipWhitespace();
      if (peek() != '"') fail("expected string key");
      const std::string key = parseString();
      skipWhitespace();
      expect(':');
      object.members[key] = parseValue();
      skipWhitespace();
      const char c = peek();
      if (c == '}') {
        ++position_;
        break;
      }
      if (c != ',') fail("expected ',' or '}'");
      ++position_;
    }
    return object;
  }
};

inline Value parse(const std::string& text) { return Parser(text).parse(); }

}  // namespace nsjson
