/* Stands in for runit-init when live/tests/run.sh boots the live medium in
 * QEMU: qxd-live-init made the root and handed over to qxd-boot, which execs
 * this as /usr/bin/runit-init. It reports what the live boot made, one
 * key=value per line, then powers the machine off. */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <unistd.h>

/* The file system type mounted on DIR (the last mount there wins), or "none". */
static void fstype(const char *dir)
{
	char line[1024], dev[256], mnt[256], type[64], found[64] = "none";
	FILE *f = fopen("/proc/self/mounts", "r");

	while (f && fgets(line, sizeof line, f))
		if (sscanf(line, "%255s %255s %63s", dev, mnt, type) == 3 && strcmp(mnt, dir) == 0)
			snprintf(found, sizeof found, "%s", type);
	if (f)
		fclose(f);
	printf("fs%s=%s\n", dir, found);
}

static void link_of(const char *key, const char *path)
{
	char buf[256];
	ssize_t n = readlink(path, buf, sizeof buf - 1);

	buf[n > 0 ? n : 0] = '\0';
	printf("%s=%s\n", key, n > 0 ? buf : "missing");
}

static int same_file(const char *a, const char *b)
{
	char x[8192], y[8192];
	ssize_t n, m;
	int fa = open(a, O_RDONLY), fb = open(b, O_RDONLY), same = fa >= 0 && fb >= 0;

	while (same) {
		n = read(fa, x, sizeof x);
		m = read(fb, y, sizeof y);
		if (n != m || n < 0 || memcmp(x, y, (size_t)n) != 0)
			same = 0;
		if (n <= 0)
			break;
	}
	if (fa >= 0)
		close(fa);
	if (fb >= 0)
		close(fb);
	return same;
}

/* Names in DIR, sorted, space separated. */
static void list(const char *key, const char *dir)
{
	struct dirent **e;
	int n = scandir(dir, &e, NULL, alphasort), i, first = 1;

	printf("%s=", key);
	for (i = 0; i < n; i++) {
		if (e[i]->d_name[0] != '.') {
			printf("%s%s", first ? "" : " ", e[i]->d_name);
			first = 0;
		}
		free(e[i]);
	}
	if (n >= 0)
		free(e);
	printf("%s\n", n < 0 ? "missing" : "");
}

static void modules(void)
{
	char line[512], name[128], all[2048] = "";
	FILE *f = fopen("/proc/modules", "r");

	while (f && fgets(line, sizeof line, f))
		if (sscanf(line, "%127s", name) == 1 && strlen(all) + strlen(name) + 2 < sizeof all) {
			strcat(all, " ");
			strcat(all, name);
		}
	if (f)
		fclose(f);
	printf("modules=%s\n", all);
}

int main(void)
{
	char booted[64] = "", path[160];
	struct stat st;
	ssize_t n;
	int fd;

	mount("sysfs", "/sys", "sysfs", MS_NOSUID | MS_NODEV | MS_NOEXEC, NULL);
	printf("LIVE-CHECK-BEGIN\n");
	printf("pid=%d\n", (int)getpid());
	n = readlink("/run/qxd/booted", booted, sizeof booted - 1);
	booted[n > 0 ? n : 0] = '\0';
	printf("booted=%s\n", booted);
	link_of("usr", "/usr");
	fstype("/");
	fstype("/qxd");
	fstype("/run/qxd/live/medium");
	fstype("/run/qxd/live/sqfs");
	fstype("/run/qxd/live/ram");
	fd = open("/qxd/probe", O_WRONLY | O_CREAT | O_CLOEXEC, 0644);
	printf("qxd=%s\n", fd < 0 && errno == EROFS ? "ro" : "rw");
	if (fd >= 0) {
		close(fd);
		unlink("/qxd/probe");
	}
	fd = open("/var/tmp/probe", O_WRONLY | O_CREAT | O_CLOEXEC, 0644);
	printf("root=%s\n", fd >= 0 ? "writable" : "read-only");
	if (fd >= 0)
		close(fd);
	snprintf(path, sizeof path, "/qxd/gens/%s/config.toml", strrchr(booted, '/') ? strrchr(booted, '/') + 1 : "?");
	printf("config=%s\n", same_file("/etc/qxd/system.toml", path) ? "of-booted-generation" : "other");
	list("keys", "/etc/qxd/keys");
	list("repo", "/run/qxd/live/medium/repo");
	printf("sfs-on-medium=%s\n", stat("/run/qxd/live/medium/qxd/live.sfs", &st) == 0 ? "yes" : "no");
	printf("desktop-files=%s\n", access("/usr/share/live-desk/hello", F_OK) == 0 ? "present" : "missing");
	link_of("bin", "/bin");
	printf("init-gone=%s\n", access("/init", F_OK) != 0 ? "yes" : "no");
	modules();
	printf("LIVE-CHECK-END\n");
	fflush(stdout);
	sync();
	reboot(RB_POWER_OFF);
	return 0;
}
