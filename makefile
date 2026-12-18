CC = gcc
FLAGS = -Wall
IFLAGS = -I./include
LFLAGS = -L./c-out/
OS := $(shell uname)
ifeq ($(OS), Darwin)
	LFLAGS += -Wl,-rpath,./c-out
else ifeq ($(OS), Linux)
	LFLAGS += -Wl,-R,./c-out
endif

default: all

all: zig-lib c

zig-lib:
	zig build -Doptimize=ReleaseFast

c: ./c/c-example.c ./c/c-grep-example.c zig-lib
	mkdir -p c-out
	cp ./zig-out/bin/* ./c-out
	cp ./zig-out/lib/* ./c-out
	$(CC) ./c/c-example.c $(FLAGS) $(IFLAGS) $(LFLAGS) -lzregex -o c-out/c-example
	$(CC) ./c/c-grep-example.c $(FLAGS) $(IFLAGS) $(LFLAGS) -lzregex -o c-out/c-grep-example
	
