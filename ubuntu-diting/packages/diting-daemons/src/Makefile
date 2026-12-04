CC ?= gcc
CFLAGS ?= -O2 -Wall -Wextra -Werror
LDFLAGS ?=

BINS = \
	liuqin-flashlight-service \
	diting-fod-overlay \
	diting-callaudio \
	diting-voice-call \
	diting-imshelper \
	diting-input-method \
	diting-wifi-band-steer

all: $(BINS)

liuqin-flashlight-service: liuqin-flashlight-service.c
	$(CC) $(CFLAGS) -o $@ $< $(LDFLAGS) -lsystemd

diting-fod-overlay: diting-fod-overlay.c
	$(CC) $(CFLAGS) -o $@ $< $(LDFLAGS) -lsystemd

diting-callaudio: diting-callaudio.c
	$(CC) $(CFLAGS) -o $@ $< $(LDFLAGS) -lsystemd -lm

diting-voice-call: diting-voice-call.c
	$(CC) $(CFLAGS) -o $@ $< $(LDFLAGS) -lsystemd

diting-imshelper: diting-imshelper.c
	$(CC) $(CFLAGS) -o $@ $< $(LDFLAGS) -lpthread

diting-input-method: diting-input-method.c
	$(CC) $(CFLAGS) -o $@ $< $(LDFLAGS) -ludev

diting-wifi-band-steer: diting-wifi-band-steer.c
	$(CC) $(CFLAGS) -o $@ $< $(LDFLAGS)

clean:
	rm -f $(BINS)

.PHONY: all clean
