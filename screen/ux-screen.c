// Status pages for the UniFi Express's 160x80 ST7735 display, drawn from userspace over spidev.
// ux-screen            run on the UX
// ux-screen -o PAGE    stay on one page (0-3)
// ux-screen -p DIR     write each page to DIR as a PPM instead, with what the case hides in red
#include <fcntl.h>
#include <glob.h>
#include <linux/gpio.h>
#include <linux/spi/spidev.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>
#include "qrcodegen.h"
#include "fonts.h"

enum { W = 160, H = 80, GPIO_BACKLIGHT = 3, GPIO_RESET = 22, GPIO_DC = 27, ROW_OFFSET = 24 };
#define RGB(r, g, b) (uint16_t)(((r) >> 3) << 11 | ((g) >> 2) << 5 | (b) >> 3)
enum { BLACK = 0, WHITE = 0xffff };
// full white glares in the dark and washes out the QR code for a phone camera
#define PAPER RGB(120, 120, 120)
#define GREY RGB(130, 140, 150)
#define DIM RGB(50, 56, 64)
#define GREEN RGB(60, 220, 120)
#define RED RGB(255, 80, 80)
#define BLUE RGB(90, 170, 255)
#define AMBER RGB(255, 180, 60)

static uint16_t fb[H][W];
static int spi = -1, lines = -1;

static struct { char ssid[64], key[80], enc[24], wan[48], dev[16], via[40], vpn[40], server[64], vpnup[4], online[4], clients[8], temp[8], host[32]; } info;

static void ms(int n) { struct timespec t = { n / 1000, n % 1000 * 1000000L }; nanosleep(&t, NULL); }
static void die(const char *what) { perror(what); exit(1); }

// --- drawing

static void rect(int x, int y, int w, int h, uint16_t c) {
	for (int j = y; j < y + h; j++) for (int i = x; i < x + w; i++)
		if (i >= 0 && i < W && j >= 0 && j < H) fb[j][i] = c;
}

static int text(int x, int y, const char *s, int big, uint16_t c) {
	int w = big ? 8 : 6, h = big ? 16 : 10;
	for (; *s; s++, x += w) for (int j = 0; j < h; j++) {
		uint8_t bits = big ? font8x16[(uint8_t)*s * 16 + j] : font6x10[(uint8_t)*s * 10 + j];
		for (int i = 0; i < w; i++) if (bits & 0x80 >> i) rect(x + i, y + j, 1, 1, c);
	}
	return x;
}

static void text_right(int x, int y, const char *s, int big, uint16_t c) { text(x - (int)strlen(s) * (big ? 8 : 6), y, s, big, c); }

static void text_centre(int y, const char *s, int big, uint16_t c) { text((W - (int)strlen(s) * (big ? 8 : 6)) / 2, y, s, big, c); }

// The window in the case is a pill: how far in from the side the rows y..y+h-1 are visible
static int inset(int y, int h) {
	int top = 40 - y, bottom = y + h - 40, d = top > bottom ? top : bottom, x = 0;
	while (x < 40 && (40 - x) * (40 - x) + d * d > 40 * 40) x++;
	return x + 3;
}

static void wrapped(int x, int y, const char *s, int columns, int rows, uint16_t c) {
	char line[32];
	for (int r = 0; r < rows && *s; r++, y += 11) { int n = snprintf(line, columns + 1, "%s", s); s += n < columns ? n : columns; text(x, y, line, 0, c); }
}

// --- pages

static void escaped(char *out, const char *s) {
	out += strlen(out);
	for (; *s; s++) { if (strchr("\\;,:\"", *s)) *out++ = '\\'; *out++ = *s; }
	*out = 0;
}

static void page_wifi(void) {
	char q[400] = "WIFI:T:";
	int open = !strcmp(info.enc, "none") || !*info.enc;
	strcat(q, open ? "nopass;S:" : "WPA;S:"); escaped(q, info.ssid);
	if (!open) { strcat(q, ";P:"); escaped(q, info.key); }
	strcat(q, ";;");
	uint8_t qr[qrcodegen_BUFFER_LEN_FOR_VERSION(5)], tmp[sizeof qr];
	rect(0, 0, 90, 80, PAPER);
	// above version 5 a module would be one pixel, too small to scan
	if (*info.ssid && qrcodegen_encodeText(q, tmp, qr, qrcodegen_Ecc_LOW, 1, 5, qrcodegen_Mask_AUTO, true)) {
		int n = qrcodegen_getSize(qr), top = (80 - 2 * n) / 2, left = 82 - 2 * n;
		for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) if (qrcodegen_getModule(qr, x, y)) rect(left + 2 * x, top + 2 * y, 2, 2, BLACK);
	} else text(24, 35, *info.ssid ? "too long" : "no Wi-Fi", 0, BLACK);
	text(95, 12, "Wi-Fi", 1, BLUE);
	wrapped(95, 32, info.ssid, 9, 2, WHITE);
	text(95, 57, "Scan me", 0, GREY);
}

static uint64_t counter(const char *name) {
	char path[96]; unsigned long long v = 0;
	snprintf(path, sizeof path, "/sys/class/net/%s/statistics/%s", info.dev, name);
	FILE *f = fopen(path, "r");
	if (f) { if (fscanf(f, "%llu", &v) != 1) v = 0; fclose(f); }
	return v;
}

static double down_mbit, up_mbit;
enum { GRAPH = 120 };
static float history[GRAPH];

static void sample(double seconds) {
	static uint64_t rx, tx; static char dev[sizeof info.dev];
	if (strcmp(dev, info.dev)) { rx = 0; down_mbit = up_mbit = 0; strcpy(dev, info.dev); }	// moved between cable and Wi-Fi
	uint64_t r = counter("rx_bytes"), t = counter("tx_bytes");
	if (rx && r >= rx && t >= tx && seconds > 0) { down_mbit = (r - rx) * 8 / 1e6 / seconds; up_mbit = (t - tx) * 8 / 1e6 / seconds; }
	rx = r; tx = t;
	memmove(history, history + 1, sizeof history - sizeof *history);
	history[GRAPH - 1] = down_mbit + up_mbit;
}

static void speed(char *out, double v) { sprintf(out, v < 9.95 ? "%.1f" : "%.0f", v); }

static void page_internet(void) {
	char s[32]; int on = !strcmp(info.online, "1");
	int blocked = !on && *info.wan && *info.vpn;	// the VPN carries the check too
	text_centre(6, on ? "Online" : blocked ? "VPN is down" : "Offline", 1, on ? GREEN : blocked ? AMBER : RED);
	snprintf(s, sizeof s, "%.24s", !*info.wan ? "not connected" : *info.via ? info.via : info.wan); text_centre(22, s, 0, GREY);
	speed(s, down_mbit); text(text(8, 34, "\x19", 1, GREEN), 34, s, 1, WHITE);
	speed(s, up_mbit); text(text(66, 34, "\x18", 1, BLUE), 34, s, 1, WHITE);
	text_right(W - 8, 38, "Mbps", 0, GREY);
	float top = 1; for (int i = 0; i < GRAPH; i++) if (history[i] > top) top = history[i];
	for (int i = 0; i < GRAPH; i++) { int h = history[i] / top * 16; rect((W - GRAPH) / 2 + i, 69 - h, 1, h + 1, h ? GREEN : DIM); }
}

static void row(int y, const char *label, const char *value, uint16_t c) { int x = inset(y + 2, 12); text(x, y + 3, label, 0, GREY); text_right(W - x, y, value, 1, c); }

static void page_status(void) {
	char s[32]; double up = 0; int t = atoi(info.temp);
	FILE *f = fopen("/proc/uptime", "r"); if (f) { if (fscanf(f, "%lf", &up) != 1) up = 0; fclose(f); }
	int m = up / 60;
	text_centre(6, info.host, 1, BLUE);
	row(22, "Wi-Fi devices", info.clients, WHITE);
	snprintf(s, sizeof s, "%d\xf8""C", t); row(38, "Temperature", *info.temp ? s : "-", t >= 85 ? RED : t >= 75 ? AMBER : WHITE);
	if (m >= 1440) snprintf(s, sizeof s, "%dd %dh", m / 1440, m / 60 % 24); else snprintf(s, sizeof s, "%dh %dm", m / 60, m % 60);
	row(54, "Up for", s, WHITE);
}

static void page_vpn(void) {
	char s[28]; int up = *info.vpnup;
	text_centre(8, up ? "VPN connected" : "VPN connecting", 1, up ? GREEN : AMBER);
	int big = strlen(info.vpn) <= 18;
	snprintf(s, sizeof s, "%.24s", info.vpn); text_centre(big ? 30 : 33, s, big, WHITE);
	snprintf(s, sizeof s, "%.22s", info.server); if (strcmp(info.vpn, info.server)) text_centre(52, s, 0, GREY);
}

static void (*const pages[])(void) = { page_wifi, page_internet, page_vpn, page_status };
static const int seconds[] = { 12, 8, 6, 6 };
enum { PAGES = sizeof pages / sizeof *pages, VPN = 2 };

static int hidden(int p) { return p == VPN && !*info.vpn; }

static void draw(int p) {
	memset(fb, 0, sizeof fb);
	pages[p]();
	// not on the QR page: they would sit in its quiet zone
	int n = PAGES - hidden(VPN), at = 0;
	for (int i = 0; p && i < PAGES; i++) if (!hidden(i)) rect(W / 2 - n * 5 / 2 + at++ * 5 + 1, 75, 3, 2, i == p ? GREY : DIM);
}

// key=value lines from ux-screen-info
static void refresh(void) {
	char line[160]; FILE *f = popen("/usr/sbin/ux-screen-info", "r");
	if (!f) return;
	memset(&info, 0, sizeof info);
	while (fgets(line, sizeof line, f)) {
		line[strcspn(line, "\n")] = 0;
		char *v = strchr(line, '='); if (!v) continue; *v++ = 0;
#define FIELD(n) if (!strcmp(line, #n)) snprintf(info.n, sizeof info.n, "%s", v)
		FIELD(ssid); FIELD(key); FIELD(enc); FIELD(wan); FIELD(dev); FIELD(via); FIELD(vpn); FIELD(server); FIELD(vpnup); FIELD(online); FIELD(clients); FIELD(temp); FIELD(host);
	}
	pclose(f);
}

// --- hardware

static void set(int line, int v) {
	struct gpio_v2_line_values lv = { .bits = (uint64_t)!!v << line, .mask = 1u << line };
	if (ioctl(lines, GPIO_V2_LINE_SET_VALUES_IOCTL, &lv) < 0) die("gpio");
}
enum { DC, RESET, BACKLIGHT };

static void send(const uint8_t *b, size_t n, int data) {
	set(DC, data);
	while (n) { size_t k = n > 4096 ? 4096 : n; if (write(spi, b, k) != (ssize_t)k) die("spi write"); b += k; n -= k; }
}
static void command(uint8_t c, const uint8_t *d, size_t n) { send(&c, 1, 0); if (n) send(d, n, 1); }
#define CMD(c, ...) do { const uint8_t d[] = { __VA_ARGS__ }; command(c, d, sizeof d); } while (0)

static void open_display(void) {
	glob_t g; uint32_t hz = 15000000; uint8_t mode = SPI_MODE_0;
	if (glob("/dev/spidev*", 0, NULL, &g) || (spi = open(g.gl_pathv[0], O_RDWR)) < 0) die("spidev");
	if (ioctl(spi, SPI_IOC_WR_MODE, &mode) < 0 || ioctl(spi, SPI_IOC_WR_MAX_SPEED_HZ, &hz) < 0) die("spi setup");
	int chip = -1; struct gpiochip_info ci;
	if (glob("/dev/gpiochip*", 0, NULL, &g)) die("gpiochip");
	for (size_t i = 0; i < g.gl_pathc; i++) {
		int fd = open(g.gl_pathv[i], O_RDWR);
		if (fd >= 0 && !ioctl(fd, GPIO_GET_CHIPINFO_IOCTL, &ci) && strstr(ci.label, "1000000.pinctrl")) { chip = fd; break; }
		close(fd);
	}
	struct gpio_v2_line_request r = { .offsets = { GPIO_DC, GPIO_RESET, GPIO_BACKLIGHT }, .consumer = "ux-screen", .num_lines = 3,
		.config = { .flags = GPIO_V2_LINE_FLAG_OUTPUT, .num_attrs = 1, .attrs = { { .attr = { .id = GPIO_V2_LINE_ATTR_ID_OUTPUT_VALUES, .values = 1 << RESET | 1 << BACKLIGHT }, .mask = 7 } } } };
	if (chip < 0 || ioctl(chip, GPIO_V2_GET_LINE_IOCTL, &r) < 0) die("gpio request");
	lines = r.fd;

	// sequence taken from stock's st7735fb.ko; the backlight is active-low and stays off until the first frame
	set(RESET, 0); ms(20); set(RESET, 1); ms(120);
	command(0x01, NULL, 0); ms(150);
	command(0x11, NULL, 0); ms(500);
	CMD(0xb1, 0x05, 0x3a, 0x3a); CMD(0xb2, 0x05, 0x3a, 0x3a); CMD(0xb3, 0x05, 0x3a, 0x3a, 0x05, 0x3a, 0x3a);
	CMD(0xb4, 0x03); CMD(0xc0, 0x0e, 0x0e, 0x04); CMD(0xc1, 0xc0); CMD(0xc2, 0x0d, 0x00); CMD(0xc3, 0x8d, 0x2a); CMD(0xc4, 0x8d, 0xee); CMD(0xc5, 0x04);
	CMD(0x36, 0xa8);
	CMD(0xe0, 0x10, 0x0e, 0x02, 0x03, 0x0e, 0x07, 0x02, 0x07, 0x0a, 0x12, 0x27, 0x37, 0x00, 0x0d, 0x0e, 0x10);
	CMD(0xe1, 0x10, 0x0e, 0x03, 0x03, 0x0f, 0x06, 0x02, 0x08, 0x0a, 0x13, 0x26, 0x36, 0x00, 0x0d, 0x0e, 0x10);
	CMD(0x3a, 0x05);
}

static void show(void) {
	static uint8_t out[W * H * 2]; static int on;
	for (int i = 0; i < W * H; i++) { uint16_t c = fb[i / W][i % W]; out[2 * i] = c >> 8; out[2 * i + 1] = c; }
	CMD(0x2a, 0, 0, 0, W - 1); CMD(0x2b, 0, ROW_OFFSET, 0, ROW_OFFSET + H - 1);
	command(0x2c, out, sizeof out);
	if (!on) { command(0x29, NULL, 0); ms(20); set(BACKLIGHT, 0); on = 1; }
}

static void preview(const char *dir) {
	char path[200];
	for (int i = 0; i < GRAPH; i++) history[i] = i % 37 * (i % 11) + (i > 90 ? 150 : 0);
	down_mbit = 387.4; up_mbit = 5.16;
	for (int p = 0; p < PAGES; p++) {
		draw(p);
		for (int y = 0; y < H; y++) { int x = inset(y, 1) - 3; rect(0, y, x, 1, RED); rect(W - x, y, x, 1, RED); }
		snprintf(path, sizeof path, "%s/page%d.ppm", dir, p);
		FILE *f = fopen(path, "wb"); if (!f) die(path);
		fprintf(f, "P6 %d %d 255\n", W, H);
		for (int i = 0; i < W * H; i++) { uint16_t c = fb[i / W][i % W]; uint8_t b[] = { (c >> 11) * 255 / 31, (c >> 5 & 63) * 255 / 63, (c & 31) * 255 / 31 }; fwrite(b, 3, 1, f); }
		fclose(f);
	}
}

int main(int argc, char **argv) {
	refresh();
	if (argc == 3 && !strcmp(argv[1], "-p")) { preview(argv[2]); return 0; }
	int only = argc == 3 && !strcmp(argv[1], "-o") ? atoi(argv[2]) % PAGES : -1;
	open_display();
	struct timespec last, now; clock_gettime(CLOCK_MONOTONIC, &last); sample(0);
	for (int p = only < 0 ? 0 : only, tick = 0, shown = 0;; tick++) {
		draw(p); show(); ms(1000);
		clock_gettime(CLOCK_MONOTONIC, &now);
		sample(now.tv_sec - last.tv_sec + (now.tv_nsec - last.tv_nsec) / 1e9); last = now;
		if (only < 0 && ++shown >= seconds[p]) { shown = 0; do p = (p + 1) % PAGES; while (hidden(p)); }
		if (tick % 10 == 9) refresh();
	}
}
