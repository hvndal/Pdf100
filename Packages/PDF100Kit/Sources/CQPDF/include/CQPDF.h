#ifndef CQPDF_H
#define CQPDF_H
#include "qpdf/qpdf-c.h"

#ifdef __cplusplus
extern "C" {
#endif

// Helpers for C++ features that qpdf's C API does not expose.
// All return 0 on success. On failure the message is available from pdf100_last_error().

const char *pdf100_last_error(void);

/// Builds missing form field appearances so filled values are visible everywhere.
int pdf100_generate_appearances(qpdf_data qpdf);

/// Draws annotations (and form fields) into page content, then removes them.
/// required_flags / forbidden_flags are PDF annotation flag masks (0 / 0 flattens all visible ones).
int pdf100_flatten_annotations(qpdf_data qpdf, int required_flags, int forbidden_flags);

/// Copies page `from_index` of `from` to position `at` (or the end if at < 0) of `to`,
/// including form fields and annotations that belong to it.
int pdf100_copy_page(qpdf_data to, qpdf_data from, int from_index, int at);

/// Keeps only the given pages, in the given order. A repeated index makes a copy of that page.
int pdf100_select_pages(qpdf_data qpdf, int const *order, size_t count);

/// Merges a page's content streams into one.
int pdf100_coalesce_contents(qpdf_data qpdf, int page_index);

/// Turns a page of `from` into a form XObject owned by `to`. Returns 0 handle on failure.
qpdf_oh pdf100_page_as_xobject(qpdf_data to, qpdf_data from, int page_index);

/// Removes unused resources from a page.
int pdf100_remove_unreferenced_resources(qpdf_data qpdf, int page_index);

/// Call after qpdf_init_write*: recompresses existing Flate streams at the highest level.
int pdf100_writer_max_compression(qpdf_data qpdf);

#ifdef __cplusplus
}
#endif
#endif
