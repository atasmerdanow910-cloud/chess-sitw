/* Stands in for runit-init when kernel/tests/smoke.sh boots a kernel in QEMU:
 * qxd-boot execs it as /usr/bin/runit-init. It reports what a real boot
 * depends on, one key=value per line, then powers the machine off. */
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/syscall.h>
#include <sys/utsname.h>
#include <unistd.h>

#ifndef MODULE_INIT_COMPRESSED_FILE
#define MODULE_INIT_COMPRESSED_FILE 4
#endif

/* The first line of a file, or "missing". */
static void show(const char *key, const char *path)
{
	char buf[512] = "";
	ssize_t n = 0;
	int fd = open(path, O_RDONLY | O_CLOEXEC);

	if (fd >= 0) {
		n = read(fd, buf, sizeof buf - 1);
		close(fd);
	}
	if (n > 0)
		buf[n] = '\0';
	buf[strcspn(buf, "\n")] = '\0';
	printf("%s=%s\n", key, fd < 0 ? "missing" : buf);
}

/* Load zram from the generation, as kmod would: the file stays compressed and
 * the kernel decompresses it and checks its signature. smoke.sh puts it there
 * only when it was given the installed modules. */
static void load_zram(const char *release)
{
	char path[256];
	int fd;

	snprintf(path, sizeof path, "/usr/lib/modules/%s/kernel/drivers/block/zram/zram.ko.zst", release);
	fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return;
	if (syscall(SYS_finit_module, fd, "", MODULE_INIT_COMPRESSED_FILE) == 0)
		printf("module=loaded\n");
	else
		printf("module=error: %s\n", strerror(errno));
	close(fd);
	printf("zram=%s\n", access("/sys/module/zram", F_OK) == 0 ? "present" : "missing");
	show("tainted", "/proc/sys/kernel/tainted");
}

int main(void)
{
	struct utsname u;
	char link[128] = "";
	ssize_t n;
	int fd;

	mount("sysfs", "/sys", "sysfs", MS_NOSUID | MS_NODEV | MS_NOEXEC, NULL);
	printf("QXD-SMOKE-BEGIN\n");
	printf("pid=%d\n", (int)getpid());
	if (uname(&u) != 0)
		strcpy(u.release, "unknown");
	printf("release=%s\n", u.release);
	n = readlink("/run/qxd/booted", link, sizeof link - 1);
	if (n > 0)
		link[n] = '\0';
	printf("booted=%s\n", link);
	fd = open("/qxd/probe", O_WRONLY | O_CREAT | O_CLOEXEC, 0644);
	printf("qxd=%s\n", fd < 0 && errno == EROFS ? "ro" : "rw");
	if (fd >= 0) {
		close(fd);
		unlink("/qxd/probe");
	}
	show("fallback", "/run/qxd/fallback");
	show("tries", "/qxd/state/boot/1.tries");
	printf("btf=%s\n", access("/sys/kernel/btf/vmlinux", R_OK) == 0 ? "present" : "missing");
	show("sched_ext", "/sys/kernel/sched_ext/state");
	show("version", "/proc/version");
	load_zram(u.release);
	printf("QXD-SMOKE-END\n");
	fflush(stdout);
	sync();
	reboot(RB_POWER_OFF);
	printf("power off failed: %s\n", strerror(errno));
	return 1;
}
