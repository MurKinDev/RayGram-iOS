import Foundation
import RayContracts

public enum RayCalculatorError: Error, Equatable, Sendable {
    case empty
    case tooLong
    case invalidCharacter(Character)
    case unexpectedEnd
    case unexpectedToken(Character)
    case divisionByZero
    case notFinite
    case trailingInput

    public var message: String {
        switch self {
        case .empty: return "the expression is empty"
        case .tooLong: return "the expression is too long"
        case let .invalidCharacter(character): return "invalid character: \(character)"
        case .unexpectedEnd: return "the expression ends unexpectedly"
        case let .unexpectedToken(character): return "unexpected token: \(character)"
        case .divisionByZero: return "division by zero"
        case .notFinite: return "the result is not a finite number"
        case .trailingInput: return "unexpected input after the expression"
        }
    }
}

/// A tiny arithmetic evaluator: `+ - * /`, parentheses, unary signs, decimal numbers. No `eval`,
/// no functions, no variables, no exponentiation. Division by zero and non-finite results fail.
public enum RayCalculator {
    public static func evaluate(_ expression: String) -> Result<Double, RayCalculatorError> {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }
        guard trimmed.count <= 256 else { return .failure(.tooLong) }
        var parser = Parser(characters: Array(trimmed))
        do {
            let value = try parser.parseExpression()
            try parser.ensureEnd()
            guard value.isFinite else { return .failure(.notFinite) }
            return .success(value)
        } catch let error as RayCalculatorError {
            return .failure(error)
        } catch {
            return .failure(.unexpectedEnd)
        }
    }

    public static func format(_ value: Double) -> String {
        guard value.isFinite else { return "not finite" }
        if value == value.rounded(), abs(value) < 9_007_199_254_740_992.0 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.12g", value)
    }

    private struct Parser {
        let characters: [Character]
        var position: Int = 0

        mutating func parseExpression() throws -> Double {
            var value = try self.parseTerm()
            while true {
                self.skipSpaces()
                guard let character = self.peek() else { return value }
                if character == "+" {
                    self.position += 1
                    value += try self.parseTerm()
                } else if character == "-" {
                    self.position += 1
                    value -= try self.parseTerm()
                } else {
                    return value
                }
                guard value.isFinite else { throw RayCalculatorError.notFinite }
            }
        }

        mutating func parseTerm() throws -> Double {
            var value = try self.parseUnary()
            while true {
                self.skipSpaces()
                guard let character = self.peek() else { return value }
                if character == "*" {
                    self.position += 1
                    value *= try self.parseUnary()
                } else if character == "/" {
                    self.position += 1
                    let divisor = try self.parseUnary()
                    if divisor == 0 {
                        throw RayCalculatorError.divisionByZero
                    }
                    value /= divisor
                } else {
                    return value
                }
                guard value.isFinite else { throw RayCalculatorError.notFinite }
            }
        }

        mutating func parseUnary() throws -> Double {
            self.skipSpaces()
            guard let character = self.peek() else { throw RayCalculatorError.unexpectedEnd }
            if character == "+" {
                self.position += 1
                return try self.parseUnary()
            }
            if character == "-" {
                self.position += 1
                return -(try self.parseUnary())
            }
            return try self.parsePrimary()
        }

        mutating func parsePrimary() throws -> Double {
            self.skipSpaces()
            guard let character = self.peek() else { throw RayCalculatorError.unexpectedEnd }
            if character == "(" {
                self.position += 1
                let value = try self.parseExpression()
                self.skipSpaces()
                guard self.peek() == ")" else { throw RayCalculatorError.unexpectedEnd }
                self.position += 1
                return value
            }
            if character.isNumber || character == "." {
                return try self.parseNumber()
            }
            throw RayCalculatorError.unexpectedToken(character)
        }

        mutating func parseNumber() throws -> Double {
            let start = self.position
            var sawDigit = false
            var sawDot = false
            while let character = self.peek() {
                if character.isNumber {
                    sawDigit = true
                    self.position += 1
                    continue
                }
                if character == ".", !sawDot {
                    sawDot = true
                    self.position += 1
                    continue
                }
                break
            }
            guard sawDigit else { throw RayCalculatorError.unexpectedEnd }
            let text = String(self.characters[start ..< self.position])
            guard let value = Double(text), value.isFinite else { throw RayCalculatorError.notFinite }
            return value
        }

        mutating func ensureEnd() throws {
            self.skipSpaces()
            if self.peek() != nil {
                throw RayCalculatorError.trailingInput
            }
        }

        mutating func skipSpaces() {
            while let character = self.peek(), character == " " || character == "\t" {
                self.position += 1
            }
        }

        func peek() -> Character? {
            guard self.position < self.characters.count else { return nil }
            return self.characters[self.position]
        }
    }
}
