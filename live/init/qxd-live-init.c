/*
 * qxd-live-init - /init of the initramfs of the Qxd live medium.
 *
 * The medium (an ISO 9660 image, on a DVD or written to a USB stick) holds
 * one squashfs, qxd/live.sfs: the /qxd of a Qxd system - one store and two
 * generations built from it, 1 = Base (console) and 2 = Desktop. The boot
 * menu picks one with qxd.gen=N; this program makes the root that an
 * installed system would have and hands over to qxd-boot:
 *
 *   1. mount /dev, /proc, /sys and a tmpfs /run;
 *   2. load the modules listed in /lib/modules/load (CD-ROM, USB storage,
 *      ISO 9660, squashfs, overlay): compressed and signed, the kernel
 *      unpacks them and checks the signature (finit_module);
 *   3. wait for the block device whose ISO 9660 volume label is qxd.live=
 *      (default QXD_LIVE) and mount it read-only on /run/qxd/live/medium;
 *      with qxd.toram, live.sfs and repo/ are copied to RAM first and the
 *      medium is let go (it can be removed);
 *   4. loop-mount live.sfs on /run/qxd/live/sqfs;
 *   5. the new root is a tmpfs; its /qxd is an overlay of the squashfs and
 *      a tmpfs, so the live session can install packages (into RAM); the
 *      rest is the skeleton of an installed root (/usr -> run/qxd/booted/usr)
 *      plus /etc/qxd: the system.toml of the generation and the repository
 *      keys, so rover works in the live session;
 *   6. move /dev, /proc, /sys and /run into it, free the initramfs, make it
 *      the root and exec /qxd/gens/N/usr/lib/qxd/qxd-boot. From there on the
 *      boot is that of an installed system: qxd-boot, runit, rover activate.
 *
 * Kernel parameters: qxd.live=LABEL, qxd.gen=N, qxd.toram, qxd.live.wait=S
 * (seconds before saying that the medium is missing; it is still waited
 * for afterwards, so a USB stick can be plugged in then).
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h> /* INT_MAX, used by CDSL_CURRENT */
#include <linux/cdrom.h>
#include <linux/loop.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/sysinfo.h>
#include <sys/vfs.h>
#include <time.h>
#include <unistd.h>

#ifndef MODULE_INIT_COMPRESSED_FILE
#define MODULE_INIT_COMPRESSED_FILE 4
#endif
#ifndef LOOP_CONFIGURE
#define LOOP_CONFIGURE 0x4C0A
struct loop_config {
	__u32 fd;
	__u32 block_size;
	struct loop_info64 info;
	__u64 __reserved[8];
};
#endif

#define LIVE "/run/qxd/live"
#define NEW "/newroot"

static void say(const char *fmt, ...)
{
	char buf[768];
	size_t len;
	va_list ap;

	len = (size_t)snprintf(buf, sizeof buf, "qxd-live: ");
	va_start(ap, fmt);
	vsnprintf(buf + len, sizeof buf - len, fmt, ap);
	va_end(ap);
	len = strlen(buf);
	if (len < sizeof buf - 1)
		buf[len++] = '\n';
	if (write(2, buf, len) < 0)
		return; /* nowhere to report it */
}

/* Something the boot cannot go on without: say what, and wait (PID 1 must
 * not exit). The machine can be switched off; nothing was written to disk. */
static _Noreturn void stuck(const char *what)
{
	say("%s", what);
	say("the live system cannot start; nothing was written to any disk");
	for (;;)
		pause();
}

static void mkdirs(const char *path, mode_t mode)
{
	char buf[256], *p;

	snprintf(buf, sizeof buf, "%s", path);
	for (p = buf + 1; *p; p++) {
		if (*p != '/')
			continue;
		*p = '\0';
		mkdir(buf, 0755);
		*p = '/';
	}
	if (mkdir(buf, mode) == 0)
		chmod(buf, mode); /* mkdir obeys the umask */
}

static int mnt(const char *src, const char *dir, const char *type, unsigned long flags, const char *data)
{
	mkdirs(dir, 0755);
	if (mount(src, dir, type, flags, data) == 0)
		return 0;
	say("cannot mount %s (%s) on %s: %s", src, type, dir, strerror(errno));
	return -1;
}

static void console(void)
{
	int fd = open("/dev/console", O_RDWR | O_NOCTTY);

	if (fd < 0)
		return;
	dup2(fd, 0);
	dup2(fd, 1);
	dup2(fd, 2);
	if (fd > 2)
		close(fd);
}

/* Value of NAME=VALUE on the kernel command line, or of the bare word NAME
 * ("1"); "" if absent. The last one wins. */
static void param(const char *cmdline, const char *name, char *out, size_t size)
{
	size_t len = strlen(name), n;
	const char *p = cmdline, *end;

	out[0] = '\0';
	while (*p) {
		p += strspn(p, " \n");
		end = p + strcspn(p, " \n");
		if ((size_t)(end - p) == len && strncmp(p, name, len) == 0) {
			snprintf(out, size, "1");
		} else if ((size_t)(end - p) > len && strncmp(p, name, len) == 0 && p[len] == '=') {
			n = (size_t)(end - p) - len - 1;
			if (n >= size)
				n = size - 1;
			memcpy(out, p + len + 1, n);
			out[n] = '\0';
		}
		p = end;
	}
}

static void slurp(const char *path, char *buf, size_t size)
{
	ssize_t n = -1;
	int fd = open(path, O_RDONLY | O_CLOEXEC);

	if (fd >= 0) {
		n = read(fd, buf, size - 1);
		close(fd);
	}
	buf[n > 0 ? n : 0] = '\0';
}

/* 2. Modules, in the order of /lib/modules/load (dependencies first). */
static void load_modules(void)
{
	char list[4096], path[512], *line, *save = NULL;
	int fd, flags;
	size_t n;

	slurp("/lib/modules/load", list, sizeof list);
	for (line = strtok_r(list, "\n", &save); line; line = strtok_r(NULL, "\n", &save)) {
		if (!line[0] || line[0] == '#')
			continue;
		snprintf(path, sizeof path, "/lib/modules/%s", line);
		fd = open(path, O_RDONLY | O_CLOEXEC);
		if (fd < 0) {
			say("module %s: %s", line, strerror(errno));
			continue;
		}
		n = strlen(path);
		flags = n > 4 && strcmp(path + n - 4, ".zst") == 0 ? MODULE_INIT_COMPRESSED_FILE : 0;
		if (syscall(SYS_finit_module, fd, "", flags) != 0 && errno != EEXIST)
			say("module %s: %s", line, strerror(errno));
		close(fd);
	}
}

/* The ISO 9660 volume label of a block device ("" if it has none): the
 * primary volume descriptor is sector 16 of 2048 bytes. */
static void iso_label(const char *dev, char *out, size_t size)
{
	unsigned char pvd[2048];
	int fd = open(dev, O_RDONLY | O_CLOEXEC | O_NONBLOCK);
	size_t n;

	out[0] = '\0';
	if (fd < 0)
		return;
	if (pread(fd, pvd, sizeof pvd, 16 * 2048) == (ssize_t)sizeof pvd && pvd[0] == 1 &&
	    memcmp(pvd + 1, "CD001", 5) == 0) {
		n = 32;
		while (n > 0 && (pvd[40 + n - 1] == ' ' || pvd[40 + n - 1] == '\0'))
			n--;
		if (n >= size)
			n = size - 1;
		memcpy(out, pvd + 40, n);
		out[n] = '\0';
	}
	close(fd);
}

/* Has the block device NAME a medium in it? Reading an empty drive only
 * fills the console with I/O errors. An empty card reader has size 0; an
 * empty DVD drive reports a made-up size, so the drive itself is asked
 * (which reads nothing from the disc). */
static int has_medium(const char *name)
{
	char path[300], size[32];
	int fd, status;

	snprintf(path, sizeof path, "/sys/class/block/%s/size", name);
	slurp(path, size, sizeof size);
	if (atoll(size) <= 0)
		return 0;
	snprintf(path, sizeof path, "/dev/%s", name);
	fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
	if (fd < 0)
		return 0;
	status = ioctl(fd, CDROM_DRIVE_STATUS, CDSL_CURRENT);
	close(fd);
	/* Not an optical drive (the ioctl fails), a disc, or a drive that cannot tell. */
	return status < 0 || status == CDS_DISC_OK || status == CDS_NO_INFO;
}

/* 3. The block device labelled LABEL, into dev; seen lists what was looked at. */
static int find_medium(const char *label, char *dev, size_t size, char *seen, size_t seen_size)
{
	char path[300], lab[40];
	struct dirent *e;
	DIR *d = opendir("/sys/class/block");
	int full;

	seen[0] = '\0';
	if (!d)
		return 0;
	while ((e = readdir(d))) {
		if (e->d_name[0] == '.' || !strncmp(e->d_name, "loop", 4) || !strncmp(e->d_name, "ram", 3) ||
		    !strncmp(e->d_name, "zram", 4))
			continue;
		full = has_medium(e->d_name);
		if (strlen(seen) + strlen(e->d_name) + 9 < seen_size) {
			strcat(seen, seen[0] ? " " : "");
			strcat(seen, e->d_name);
			if (!full)
				strcat(seen, " (empty)");
		}
		if (!full)
			continue;
		snprintf(path, sizeof path, "/dev/%s", e->d_name);
		iso_label(path, lab, sizeof lab);
		if (lab[0] && strcmp(lab, label) == 0) {
			snprintf(dev, size, "%s", path);
			closedir(d);
			return 1;
		}
	}
	closedir(d);
	return 0;
}

static void sleep_ms(long ms)
{
	struct timespec ts = { ms / 1000, (ms % 1000) * 1000000L };

	nanosleep(&ts, NULL);
}

static void wait_medium(const char *label, long wait_s, char *dev, size_t size)
{
	char seen[512];
	long waited = 0, warned = -10000; /* the first note comes after wait_s */

	while (!find_medium(label, dev, size, seen, sizeof seen)) {
		if (waited >= wait_s * 1000 && waited - warned >= 10000) {
			say("no medium labelled %s yet (block devices: %s). Plug in the USB stick or insert the "
			    "DVD with Qxd Linux; still waiting. / Носитель %s не найден: вставьте флешку или диск "
			    "с Qxd Linux, ожидание продолжается.",
			    label, seen[0] ? seen : "none", label);
			warned = waited;
		}
		sleep_ms(250);
		waited += 250;
	}
}

/* Copy a regular file; -1 on error. */
static int copy_file(const char *from, const char *to)
{
	char buf[1 << 16];
	ssize_t n;
	int in, out, ok = 1;
	struct stat st;

	in = open(from, O_RDONLY | O_CLOEXEC);
	if (in < 0)
		return -1;
	if (fstat(in, &st) != 0)
		st.st_mode = 0644;
	out = open(to, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, st.st_mode & 0777);
	if (out < 0) {
		close(in);
		return -1;
	}
	while ((n = read(in, buf, sizeof buf)) > 0)
		if (write(out, buf, (size_t)n) != n) {
			ok = 0;
			break;
		}
	if (n < 0)
		ok = 0;
	close(in);
	if (close(out) != 0)
		ok = 0;
	return ok ? 0 : -1;
}

/* Copy the regular files of a directory, and with deep its subdirectories. */
static int copy_tree(const char *from, const char *to, int deep)
{
	char a[512], b[512];
	struct dirent *e;
	struct stat st;
	DIR *d = opendir(from);
	int rc = 0;

	if (!d)
		return -1;
	mkdirs(to, 0755);
	while ((e = readdir(d))) {
		if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, ".."))
			continue;
		snprintf(a, sizeof a, "%s/%s", from, e->d_name);
		snprintf(b, sizeof b, "%s/%s", to, e->d_name);
		if (lstat(a, &st) != 0)
			rc = -1;
		else if (S_ISDIR(st.st_mode) && deep)
			rc |= copy_tree(a, b, deep);
		else if (S_ISREG(st.st_mode))
			rc |= copy_file(a, b);
	}
	closedir(d);
	return rc;
}

/* With qxd.toram: the squashfs and the repository index into RAM, then the
 * medium is unmounted. Returns the path of live.sfs to use. The index (not
 * the packages a full medium may carry) goes to /run, so that it can be put
 * where qxd-install looks for it, /run/qxd/live/medium/repo, by a rename
 * within the same file system. */
static const char *to_ram(void)
{
	static const char *sfs_medium = LIVE "/medium/qxd/live.sfs";
	struct stat st;
	struct sysinfo si;
	unsigned long long need, have;

	if (stat(sfs_medium, &st) != 0 || sysinfo(&si) != 0)
		return sfs_medium;
	need = (unsigned long long)st.st_size + (256ULL << 20); /* and room to run */
	have = (unsigned long long)si.freeram * si.mem_unit;
	if (need > have) {
		say("qxd.toram: %llu MiB of RAM free, %llu MiB needed; running from the medium",
		    have >> 20, need >> 20);
		return sfs_medium;
	}
	say("qxd.toram: copying the system to RAM (%lld MiB)", (long long)(st.st_size >> 20));
	/* /run is a tmpfs of half the RAM by default; this one may use it all. */
	if (mnt("ram", LIVE "/ram", "tmpfs", MS_NOSUID | MS_NODEV, "mode=0755,size=100%") != 0 ||
	    copy_file(sfs_medium, LIVE "/ram/live.sfs") != 0 ||
	    (access(LIVE "/medium/repo", F_OK) == 0 && copy_tree(LIVE "/medium/repo", LIVE "/repo", 0) != 0)) {
		say("qxd.toram: copying failed; running from the medium");
		umount2(LIVE "/ram", MNT_DETACH);
		return sfs_medium;
	}
	if (umount2(LIVE "/medium", 0) != 0) {
		say("qxd.toram: cannot let the medium go (%s); it stays mounted", strerror(errno));
		return LIVE "/ram/live.sfs";
	}
	mkdirs(LIVE "/medium", 0755);
	if (access(LIVE "/repo", F_OK) == 0 && rename(LIVE "/repo", LIVE "/medium/repo") != 0)
		say("qxd.toram: repository index not kept: %s", strerror(errno));
	return LIVE "/ram/live.sfs";
}

/* 4. Attach FILE to a free loop device, read-only; its path into dev.
 * Returns the open loop device: with LO_FLAGS_AUTOCLEAR the kernel unbinds
 * it at its last close, so it stays open until the squashfs is mounted on
 * it (the mount then holds it, and frees it when unmounted). */
static int loop_attach(const char *file, char *dev, size_t size)
{
	struct loop_config cfg;
	int ctl, n, fd, lfd = -1, tries;

	ctl = open("/dev/loop-control", O_RDWR | O_CLOEXEC);
	if (ctl < 0)
		return -1;
	n = ioctl(ctl, LOOP_CTL_GET_FREE);
	close(ctl);
	if (n < 0)
		return -1;
	snprintf(dev, size, "/dev/loop%d", n);
	for (tries = 0; tries < 100 && lfd < 0; tries++) { /* devtmpfs adds the node */
		lfd = open(dev, O_RDONLY | O_CLOEXEC);
		if (lfd < 0)
			sleep_ms(20);
	}
	fd = open(file, O_RDONLY | O_CLOEXEC);
	if (lfd < 0 || fd < 0) {
		if (lfd >= 0)
			close(lfd);
		if (fd >= 0)
			close(fd);
		return -1;
	}
	memset(&cfg, 0, sizeof cfg);
	cfg.fd = (unsigned)fd;
	cfg.info.lo_flags = LO_FLAGS_READ_ONLY | LO_FLAGS_AUTOCLEAR;
	snprintf((char *)cfg.info.lo_file_name, sizeof cfg.info.lo_file_name, "%s", file);
	if (ioctl(lfd, LOOP_CONFIGURE, &cfg) != 0) {
		/* Kernels before 5.8. */
		if (ioctl(lfd, LOOP_SET_FD, fd) != 0 || ioctl(lfd, LOOP_SET_STATUS64, &cfg.info) != 0) {
			close(fd);
			close(lfd);
			return -1;
		}
	}
	close(fd);
	return lfd;
}

/* 5. The skeleton of an installed Qxd root (rover's root_layout). */
static void skeleton(void)
{
	static const char *const dirs[] = {
		"qxd", "etc/qxd/keys", "var/lib/qxd/sv", "var/service", "var/usrlocal", "var/opt", "var/log",
		"var/cache", "run", "home", "boot", "proc", "sys", "dev", "mnt", "srv", NULL,
	};
	static const char *const links[][2] = {
		{ "run/qxd/booted/usr", "usr" }, { "usr/bin", "bin" }, { "usr/bin", "sbin" },
		{ "usr/lib", "lib" },            { "usr/lib", "lib64" }, { "var/opt", "opt" },
	};
	char path[256];
	size_t i;

	for (i = 0; dirs[i]; i++) {
		snprintf(path, sizeof path, NEW "/%s", dirs[i]);
		mkdirs(path, 0755);
	}
	mkdirs(NEW "/root", 0700);
	mkdirs(NEW "/tmp", 01777);
	mkdirs(NEW "/var/tmp", 01777);
	for (i = 0; i < sizeof links / sizeof links[0]; i++) {
		snprintf(path, sizeof path, NEW "/%s", links[i][1]);
		if (symlink(links[i][0], path) != 0)
			say("cannot link /%s: %s", links[i][1], strerror(errno));
	}
}

/* /etc/qxd of the live session: the system.toml the generation was built
 * from, and the repository keys the medium was built with. */
static void live_etc(const char *gen)
{
	char from[256];
	struct dirent *e;
	DIR *d;

	snprintf(from, sizeof from, NEW "/qxd/gens/%s/config.toml", gen);
	if (copy_file(from, NEW "/etc/qxd/system.toml") != 0)
		say("no %s: rover has no system.toml in the live session", from + strlen(NEW));
	d = opendir(LIVE "/sqfs/live/keys");
	if (!d)
		return;
	while ((e = readdir(d))) {
		char a[512], b[512];

		if (e->d_name[0] == '.')
			continue;
		snprintf(a, sizeof a, LIVE "/sqfs/live/keys/%s", e->d_name);
		snprintf(b, sizeof b, NEW "/etc/qxd/keys/%s", e->d_name);
		if (copy_file(a, b) != 0)
			say("cannot copy the key %s", e->d_name);
	}
	closedir(d);
}

/* Remove the initramfs (a ramfs/tmpfs that cannot be unmounted) so its
 * memory is given back: everything on the root's device, not below other
 * mounts. */
static void free_initramfs(const char *dir, dev_t rootdev)
{
	char path[512];
	struct dirent *e;
	struct stat st;
	DIR *d = opendir(dir);

	if (!d)
		return;
	while ((e = readdir(d))) {
		if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, ".."))
			continue;
		snprintf(path, sizeof path, "%s/%s", strcmp(dir, "/") ? dir : "", e->d_name);
		if (lstat(path, &st) != 0 || st.st_dev != rootdev)
			continue;
		if (S_ISDIR(st.st_mode)) {
			free_initramfs(path, rootdev);
			rmdir(path);
		} else {
			unlink(path);
		}
	}
	closedir(d);
}

static int valid_gen(const char *g)
{
	size_t n = strlen(g);

	return n > 0 && n <= 9 && strspn(g, "0123456789") == n;
}

int main(void)
{
	static const char *const moved[] = { "/dev", "/proc", "/sys", "/run" };
	char cmdline[4096], label[64], gen[16], toram[8], wait[16], dev[300], loopdev[64], boot[96];
	char lower[256];
	const char *sfs;
	struct stat st;
	size_t i;
	int lfd;

	umask(022);
	mnt("devtmpfs", "/dev", "devtmpfs", MS_NOSUID, "mode=0755");
	console();
	mnt("proc", "/proc", "proc", MS_NOSUID | MS_NODEV | MS_NOEXEC, NULL);
	mnt("sysfs", "/sys", "sysfs", MS_NOSUID | MS_NODEV | MS_NOEXEC, NULL);
	mnt("run", "/run", "tmpfs", MS_NOSUID | MS_NODEV, "mode=0755");

	slurp("/proc/cmdline", cmdline, sizeof cmdline);
	param(cmdline, "qxd.live", label, sizeof label);
	if (!label[0] || !strcmp(label, "1"))
		snprintf(label, sizeof label, "QXD_LIVE");
	param(cmdline, "qxd.gen", gen, sizeof gen);
	param(cmdline, "qxd.toram", toram, sizeof toram);
	param(cmdline, "qxd.live.wait", wait, sizeof wait);

	load_modules();
	wait_medium(label, wait[0] ? atol(wait) : 20, dev, sizeof dev);
	say("medium %s on %s", label, dev);
	if (mnt(dev, LIVE "/medium", "iso9660", MS_RDONLY | MS_NOSUID | MS_NODEV, NULL) != 0)
		stuck("the medium cannot be mounted");

	sfs = toram[0] && strcmp(toram, "0") ? to_ram() : LIVE "/medium/qxd/live.sfs";
	lfd = loop_attach(sfs, loopdev, sizeof loopdev);
	if (lfd < 0) {
		say("cannot attach %s to a loop device: %s", sfs, strerror(errno));
		stuck("no system image");
	}
	if (mnt(loopdev, LIVE "/sqfs", "squashfs", MS_RDONLY | MS_NOSUID | MS_NODEV, NULL) != 0)
		stuck("the system image (squashfs) cannot be mounted: damaged medium?");
	close(lfd);

	/* The new root and its /qxd: squashfs below, RAM above. */
	if (mnt("root", NEW, "tmpfs", 0, "mode=0755") != 0)
		stuck("no tmpfs for the root");
	skeleton();
	mkdirs(LIVE "/rw/upper", 0755);
	mkdirs(LIVE "/rw/work", 0755);
	snprintf(lower, sizeof lower, "lowerdir=%s,upperdir=%s,workdir=%s", LIVE "/sqfs", LIVE "/rw/upper",
		 LIVE "/rw/work");
	if (mnt("qxd", NEW "/qxd", "overlay", 0, lower) != 0)
		stuck("the overlay on /qxd cannot be mounted");

	if (!valid_gen(gen)) {
		char link[64];
		ssize_t n = readlink(NEW "/qxd/gens/current", link, sizeof link - 1);

		snprintf(gen, sizeof gen, "%s", "");
		if (n > 0) {
			link[n] = '\0';
			snprintf(gen, sizeof gen, "%s", strrchr(link, '/') ? strrchr(link, '/') + 1 : link);
		}
	}
	snprintf(boot, sizeof boot, "/qxd/gens/%s/usr/lib/qxd/qxd-boot", gen);
	{
		char full[128];

		snprintf(full, sizeof full, NEW "%s", boot);
		if (!valid_gen(gen) || stat(full, &st) != 0)
			stuck("the image has no such generation (qxd.gen) or no qxd-boot in it");
	}
	live_etc(gen);
	say("starting generation %s", gen);

	for (i = 0; i < sizeof moved / sizeof moved[0]; i++) {
		char to[64];

		snprintf(to, sizeof to, NEW "%s", moved[i]);
		if (mount(moved[i], to, NULL, MS_MOVE, NULL) != 0)
			say("cannot move %s: %s", moved[i], strerror(errno));
	}
	if (stat("/", &st) == 0)
		free_initramfs("/", st.st_dev);
	if (chdir(NEW) != 0 || mount(NEW, "/", NULL, MS_MOVE, NULL) != 0 || chroot(".") != 0 || chdir("/") != 0)
		stuck("cannot switch to the new root");
	console();
	{
		char *const argv[] = { "qxd-boot", NULL };

		execv(boot, argv);
	}
	say("cannot start %s: %s", boot, strerror(errno));
	stuck("qxd-boot did not start");
}
