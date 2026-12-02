.PHONY: all setup compile format format-check credo dialyzer test lint check clean

# Default target
all: check

# Install dependencies
setup:
	mix deps.get
	mix setup

# Compile with warnings as errors to ensure clean code
compile:
	mix compile --warnings-as-errors

# Run the Elixir formatter
format:
	mix format

# Check that all files are formatted (useful for CI)
format-check:
	mix format --check-formatted

# Run the Credo linter strictly
credo:
	mix credo --strict

# Run Dialyzer for static type checking
dialyzer:
	mix dialyzer

# Run the test suite
test:
	mix test

# Run all linting/formatting checks
lint: format-check credo dialyzer

# The ultimate check: setup, compile, lint, and test
check: setup compile lint test

# Clean build artifacts
clean:
	mix clean
	mix deps.clean --all
