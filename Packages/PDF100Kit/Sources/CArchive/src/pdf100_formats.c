/* PDF 100: only the RAR readers are vendored, so "by code" lookups are limited to them. */
#include "archive_platform.h"
#include <errno.h>
#include "archive.h"
#include "archive_private.h"
int archive_read_support_format_by_code(struct archive *a, int code)
{
	switch (code & ARCHIVE_FORMAT_BASE_MASK) {
	case ARCHIVE_FORMAT_RAR: return archive_read_support_format_rar(a);
	case ARCHIVE_FORMAT_RAR_V5: return archive_read_support_format_rar5(a);
	}
	archive_set_error(a, ARCHIVE_ERRNO_PROGRAMMER, "Unsupported format");
	return (ARCHIVE_FATAL);
}
