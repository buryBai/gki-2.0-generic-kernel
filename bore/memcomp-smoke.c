// SPDX-License-Identifier: GPL-2.0
/* PID 1 for the throwaway QEMU guest only. */
#define _GNU_SOURCE
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/swap.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <sys/wait.h>
#include <unistd.h>

#define MC "/sys/kernel/mm/memcomp/"
#define BYTES (4UL << 20)
#define CHECK(expr) do { if (!(expr)) { \
	printf("FAIL line %d: %s\n", __LINE__, #expr); \
	reboot(RB_POWER_OFF); _exit(1); } } while (0)

static unsigned long long stored(void)
{
	unsigned long long orig, comp, pool;
	FILE *fp = fopen(MC "stat", "r");

	CHECK(fp && fscanf(fp, "%llu%llu%llu", &orig, &comp, &pool) == 3);
	fclose(fp);
	printf("stat %llu %llu %llu\n", orig, comp, pool);
	return orig;
}

static uint32_t pattern(size_t i)
{
	/* Alternate zero pages with compressible, page-specific contents. */
	return (i / 1024) % 2 ? (i / 1024) * 113 + i % 17 : 0;
}

static void exercise(int fd)
{
	unsigned long long base = stored();
	uint32_t *buf;
	size_t i;
	pid_t child;
	int status;

	if (fd >= 0)
		CHECK(!ftruncate(fd, BYTES));
	buf = mmap(NULL, BYTES, PROT_READ | PROT_WRITE,
		   fd < 0 ? MAP_PRIVATE | MAP_ANONYMOUS : MAP_SHARED, fd, 0);
	CHECK(buf != MAP_FAILED);
	for (i = 0; i < BYTES / sizeof(*buf); i++)
		buf[i] = pattern(i);
	CHECK(!madvise(buf, BYTES, MADV_PAGEOUT));
	CHECK(stored() > base);
	if (fd < 0) {
		child = fork();
		CHECK(child >= 0);
		if (!child) {
			for (i = 0; i < BYTES / sizeof(*buf); i++) {
				if (buf[i] != pattern(i))
					_exit(2);
				buf[i] ^= 0x55;
			}
			_exit(0);
		}
		CHECK(waitpid(child, &status, 0) == child && !status);
	}
	for (i = 0; i < BYTES / sizeof(*buf); i++)
		CHECK(buf[i] == pattern(i));
	CHECK(stored() == base);
	for (i = 0; i < BYTES / sizeof(*buf); i += 1024)
		buf[i] += 1;
	CHECK(!madvise(buf, BYTES, MADV_PAGEOUT));
	CHECK(stored() > base);
	CHECK(!munmap(buf, BYTES));
	if (fd >= 0)
		CHECK(!ftruncate(fd, 0));
	CHECK(stored() == base);
	puts(fd < 0 ? "anon+COW passed" : "tmpfs+truncate passed");
}

/* Only the emulated guest's freshly created in-memory device is used. */
static void start_zram(void)
{
	unsigned int major_id, minor_id;
	char buf[1024];
	uint32_t hdr[1024] = { 0 };
	FILE *fp;
	int fd;

	CHECK(!mount("proc", "/proc", "proc", 0, NULL));
	fp = fopen("/proc/cmdline", "r");
	CHECK(fp && fgets(buf, sizeof(buf), fp) && strstr(buf, "memcomp_smoke_guest=1"));
	fclose(fp);
	fp = fopen("/sys/block/zram0/dev", "r");
	CHECK(fp && fscanf(fp, "%u:%u", &major_id, &minor_id) == 2);
	fclose(fp);
	fp = fopen("/sys/block/zram0/comp_algorithm", "r");
	CHECK(fp && fgets(buf, sizeof(buf), fp) && strstr(buf, "[lz4kd]"));
	fclose(fp);
	CHECK(!mknod("/dev/zram0", S_IFBLK | 0600, makedev(major_id, minor_id)));
	fd = open("/sys/block/zram0/disksize", O_WRONLY);
	CHECK(fd >= 0 && write(fd, "67108864", 8) == 8);
	close(fd);
	hdr[256] = 1;
	hdr[257] = 16383;
	memcpy((char *)hdr + sizeof(hdr) - 10, "SWAPSPACE2", 10);
	fd = open("/dev/zram0", O_WRONLY);
	CHECK(fd >= 0 && write(fd, hdr, sizeof(hdr)) == sizeof(hdr));
	CHECK(!fsync(fd));
	close(fd);
	CHECK(!swapon("/dev/zram0", 0));
	puts("zram0 lz4kd swap active");
}

int main(void)
{
	int console, fd;

	if (getpid() != 1)
		return 1;
	mknod("/dev/console", S_IFCHR | 0600, makedev(5, 1));
	console = open("/dev/console", O_RDWR);
	dup2(console, 1);
	dup2(console, 2);
	setbuf(stdout, NULL);
	CHECK(!mount("sysfs", "/sys", "sysfs", 0, NULL));
	CHECK(!mount("tmpfs", "/tmp", "tmpfs", 0, NULL));
	CHECK(access("/sys/block/zram0", F_OK) == 0);
	start_zram();
	exercise(-1);
	fd = open("/tmp/test", O_RDWR | O_CREAT, 0600);
	CHECK(fd >= 0);
	exercise(fd);
	close(fd);
	CHECK(!swapoff("/dev/zram0"));
	puts("MEMCOMP_SMOKE_PASS");
	reboot(RB_POWER_OFF);
	return 0;
}
