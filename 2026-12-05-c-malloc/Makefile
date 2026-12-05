CC      ?= gcc
CFLAGS  ?= -O2 -g -Wall -Wextra
LIBS    = -lpthread

all: libmallard.so stress bench

libmallard.so: mallard.c
	$(CC) $(CFLAGS) -fPIC -shared -fvisibility=hidden -o $@ $< $(LIBS)

# mallard is linked in statically, so it is the allocator for the whole process
stress: tests/stress.c mallard.c
	$(CC) $(CFLAGS) -o $@ tests/stress.c mallard.c $(LIBS)

bench: tests/bench.c
	$(CC) $(CFLAGS) -o $@ $< $(LIBS)

test: all
	./stress 1 400000 1
	./stress 2 1000000 2
	./stress 8 250000 3
	./tests/real_programs.sh

benchmark: all
	./tests/run_bench.sh

clean:
	rm -f libmallard.so stress bench

.PHONY: all test benchmark clean
