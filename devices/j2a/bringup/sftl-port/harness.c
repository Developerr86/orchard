/* Userspace harness: mount Orchard's SFTL (ported to 8 KiB pages) against the
 * iPad3,3 NAND dumps and read logical pages. Pages the FTL asks for that were
 * not dumped are written to missing.rows ("lane slc page-in-lane-view") so
 * tools/nandstream.py can fetch them and the run can be repeated.
 *   harness store.idx [lpage ...]      prints mount info; dumps lpage reads to lpage-N.bin
 */
#include "linux/kernel.h"
#include "linux/mtd/apple-ppn.h"
#include "apple-sftl.h"

#define RAW 8224
#define KEY(l, s, b, p) (((u32)(l) << 20) | ((u32)(s) << 19) | ((u32)(b) << 8) | (u32)(p))

struct ent { char *file; long off; int hdr; u8 st; };
static struct ent *store;		/* indexed by KEY: lane 3 bits, slc 1, block 11, page 8 */
static FILE *missing;
static unsigned long nmissing, nreads;

static int load_store(const char *idx)
{
	FILE *f = fopen(idx, "r");
	char file[1024];
	int lane, slc, blk, page, st, hdr;
	long off;
	unsigned n = 0;

	if (!f)
		return -1;
	store = calloc(1u << 23, sizeof(*store));
	while (fscanf(f, "%d %d %d %d %d %1023s %ld %d", &lane, &slc, &blk, &page, &st, file, &off, &hdr) == 8) {
		struct ent *e = &store[KEY(lane, slc, blk, page)];

		if (e->file)	/* first copy wins; all dumps of a page agree */
			continue;
		e->file = strdup(file);
		e->off = off;
		e->hdr = hdr;
		e->st = st;
		n++;
	}
	fclose(f);
	fprintf(stderr, "store: %u pages\n", n);
	return 0;
}

/* SFTL's (bus, cau) is a lane: lane = bus + 2 * cau, cau being the bus-level index. */
static int read_page(void *priv, unsigned int bus, unsigned int cau, unsigned int block,
		     unsigned int page, bool context, u8 *data, u8 *oob, u8 *status)
{
	unsigned lane = bus + 2 * cau, c;
	struct ent *e;
	u8 raw[RAW];
	FILE *f;

	nreads++;
	if (lane > 7 || block > 2047 || page > 255)
		return -EINVAL;
	e = &store[KEY(lane, context, block, page)];
	if (!e->file) {
		fprintf(missing, "%u %d %u\n", lane, context ? 1 : 0, block * (context ? 128 : 256) + page);
		nmissing++;
		*status = 0;
		return -EIO;
	}
	f = fopen(e->file, "rb");
	if (!f) {
		perror(e->file);
		return -EIO;
	}
	fseek(f, e->off + (e->hdr ? 4 : 0), SEEK_SET);
	if (fread(raw, 1, RAW, f) != RAW) {
		fclose(f);
		return -EIO;
	}
	fclose(f);
	for (c = 0; c < 2; c++) {
		memcpy(data + c * 4096, raw + c * 4112, 1024);
		memcpy(data + c * 4096 + 1024, raw + c * 4112 + 1040, 3072);
		memcpy(oob + c * 16, raw + c * 4112 + 1024, 16);
	}
	*status = e->st;
	return 0;
}

static const struct apple_ppn_ops ops = { .read_page = read_page };

int main(int argc, char **argv)
{
	struct apple_ppn ppn = {
		.ops = &ops, .buses = 2, .caus = 4, .blocks = 2048, .pages = 256,
		.page_size = 8192, .oob_size = 32,
	};
	struct apple_sftl_info info;
	struct apple_sftl *sftl;
	int ret, i;

	if (argc < 2 || load_store(argv[1]))
		return 2;
	missing = fopen("missing.rows", "w");
	ret = apple_sftl_load(&ppn, &sftl);
	fprintf(stderr, "apple_sftl_load: %d (%s), %lu page reads, %lu missing\n",
		ret, ret ? strerror(-ret) : "ok", nreads, nmissing);
	if (ret) {
		fclose(missing);
		return 1;
	}
	apple_sftl_get_info(sftl, &info);
	printf("read_only %d logical_pages %u disk_pages %u runs %u checkpoint %#llx sequence %#llx journal %#llx\n",
	       info.read_only, info.logical_pages, info.disk_pages, info.nr_runs,
	       (unsigned long long)info.checkpoint_sequence, (unsigned long long)info.sequence,
	       (unsigned long long)info.journal_sequence);
	for (i = 2; i < argc; i++) {
		u32 lp = strtoul(argv[i], NULL, 0);
		u8 buf[4096];
		char name[64];
		FILE *o;

		nmissing = 0;
		ret = apple_sftl_read(sftl, lp, buf);
		printf("lpage %u: %d%s\n", lp, ret, nmissing ? " (missing pages)" : "");
		if (!ret) {
			snprintf(name, sizeof(name), "lpage-%u.bin", lp);
			o = fopen(name, "wb");
			fwrite(buf, 1, sizeof(buf), o);
			fclose(o);
		}
	}
	fclose(missing);
	apple_sftl_free(sftl);
	return 0;
}
