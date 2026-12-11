CXX      ?= g++
CXXFLAGS ?= -O2 -std=c++17 -Wall -Wextra -pthread
HEADERS  := $(wildcard src/*.hpp)

birch: src/main.cpp $(HEADERS)
	$(CXX) $(CXXFLAGS) -o $@ src/main.cpp

# Sanitizer build used by the corruption fuzzer.
birch-asan: src/main.cpp $(HEADERS)
	$(CXX) -O1 -g -std=c++17 -pthread -fsanitize=address,undefined -fno-sanitize-recover=undefined -o $@ src/main.cpp

test: birch birch-asan
	python3 tests/compat.py
	python3 tests/fuzz.py
	python3 tests/corrupt.py

clean:
	rm -f birch birch-asan

.PHONY: test clean
