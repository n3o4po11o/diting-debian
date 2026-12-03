CC ?= gcc
CFLAGS ?= -O2 -Wall -Wextra -Werror
LDFLAGS ?=

all: diting-dpms diting-lockscreen-powerkey

diting-dpms: diting-dpms.c dpms-client.c dpms-client.h
	$(CC) $(CFLAGS) -o $@ diting-dpms.c dpms-client.c $(LDFLAGS) -lwayland-client

diting-lockscreen-powerkey: diting-lockscreen-powerkey.c dpms-client.c dpms-client.h
	$(CC) $(CFLAGS) -o $@ diting-lockscreen-powerkey.c dpms-client.c $(LDFLAGS) -lsystemd -lwayland-client

clean:
	rm -f diting-dpms diting-lockscreen-powerkey

.PHONY: all clean
