/* Stands in for runit-init when kernel/tests/smoke.sh boots a kernel in QEMU:
 * qxd-boot execs it as /usr/bin/runit-init. It reports what a real boot
 * depends on, one key=value per line, then powers the machine off. */
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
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

static char *trim(char *s)
{
	char *e;

	while (isspace((unsigned char)*s))
		s++;
	e = s + strlen(s);
	while (e > s && isspace((unsigned char)e[-1]))
		*--e = '\0';
	return s;
}

static int is_conf(const struct dirent *d)
{
	size_t n = strlen(d->d_name);

	return n > 5 && strcmp(d->d_name + n - 5, ".conf") == 0;
}

/* Apply /etc/sysctl.d/\*.conf in name order, as runit's stage 1 does
 * (sysctl_apply in system/runit/functions): "key = value" lines, "#" and ";"
 * comments, dots in a key are path separators. smoke.sh puts rover's
 * defaults there, so every key they set is tried on this kernel. */
static void apply_sysctl(void)
{
	struct dirent **ent;
	int n = scandir("/etc/sysctl.d", &ent, is_conf, alphasort);
	int applied = 0, failed = 0;

	for (int i = 0; i < n; i++) {
		char path[512], line[512];
		FILE *f;

		snprintf(path, sizeof path, "/etc/sysctl.d/%s", ent[i]->d_name);
		f = fopen(path, "r");
		while (f && fgets(line, sizeof line, f)) {
			char proc[512], *l = trim(line), *eq, *k, *v;
			ssize_t w = -1;
			int fd;

			if (*l == '\0' || *l == '#' || *l == ';' || !(eq = strchr(l, '=')))
				continue;
			*eq = '\0';
			k = trim(l);
			v = trim(eq + 1);
			snprintf(proc, sizeof proc, "/proc/sys/%s", k);
			if (!strchr(k, '/'))
				for (char *p = proc + strlen("/proc/sys/"); *p; p++)
					if (*p == '.')
						*p = '/';
			errno = 0;
			fd = open(proc, O_WRONLY | O_CLOEXEC);
			if (fd >= 0) {
				w = write(fd, v, strlen(v));
				close(fd);
			}
			if (w == (ssize_t)strlen(v)) {
				applied++;
			} else {
				failed++;
				printf("sysctl_fail=%s = %s: %s\n", k, v, strerror(errno));
			}
		}
		if (f)
			fclose(f);
		free(ent[i]);
	}
	if (n >= 0)
		free(ent);
	printf("sysctl_applied=%d\nsysctl_failed=%d\n", applied, failed);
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
	show("sched_bore", "/proc/sys/kernel/sched_bore");
	show("tcp_cc", "/proc/sys/net/ipv4/tcp_congestion_control");
	show("tcp_cc_available", "/proc/sys/net/ipv4/tcp_available_congestion_control");
	show("qdisc", "/proc/sys/net/core/default_qdisc");
	show("version", "/proc/version");
	apply_sysctl();
	show("swappiness", "/proc/sys/vm/swappiness");
	show("dirty_bytes", "/proc/sys/vm/dirty_bytes");
	show("tcp_fastopen", "/proc/sys/net/ipv4/tcp_fastopen");
	show("tcp_rmem", "/proc/sys/net/ipv4/tcp_rmem");
	load_zram(u.release);
	printf("QXD-SMOKE-END\n");
	fflush(stdout);
	sync();
	reboot(RB_POWER_OFF);
	printf("power off failed: %s\n", strerror(errno));
	return 1;
}
