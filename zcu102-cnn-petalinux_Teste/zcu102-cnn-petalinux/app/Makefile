# Compilação cruzada para ARM64 (Cortex-A53). Uso: make -C app
CROSS  ?= aarch64-linux-gnu-
CC     := $(CROSS)gcc
CFLAGS ?= -O2 -Wall -Wextra -static
APPS   :=

.PHONY: all clean
all: $(APPS)

%: %.c cnn_hw.h
	$(CC) $(CFLAGS) -o $@ $<

clean:
	rm -f $(APPS)
