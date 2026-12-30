// PDF 100: a thin C layer over qpdf C++ helpers that qpdf-c.h does not expose.
#include <qpdf/QPDF.hh>
#include <qpdf/QPDFAcroFormDocumentHelper.hh>
#include <qpdf/QPDFPageDocumentHelper.hh>
#include <qpdf/QPDFPageObjectHelper.hh>
#include <qpdf/QPDFWriter.hh>
#include <qpdf/Pl_Flate.hh>
#include <qpdf/qpdf-c_impl.hh>
#include "../include/CQPDF.h"
#include <set>
#include <string>

static thread_local std::string last_error;

template <class F>
static int guarded(F&& body)
{
    try {
        body();
        last_error.clear();
        return 0;
    } catch (std::exception const& e) {
        last_error = e.what();
    } catch (...) {
        last_error = "unknown error";
    }
    return 1;
}

static qpdf_oh store(qpdf_data q, QPDFObjectHandle const& h)
{
    qpdf_oh oh = ++q->next_oh;
    q->oh_cache[oh] = h;
    return oh;
}

extern "C" {

const char* pdf100_last_error(void) { return last_error.c_str(); }

int pdf100_generate_appearances(qpdf_data q)
{
    return guarded([&] { QPDFAcroFormDocumentHelper(*q->qpdf).generateAppearancesIfNeeded(); });
}

int pdf100_flatten_annotations(qpdf_data q, int required_flags, int forbidden_flags)
{
    return guarded([&] {
        QPDFAcroFormDocumentHelper(*q->qpdf).generateAppearancesIfNeeded();
        QPDFPageDocumentHelper(*q->qpdf).flattenAnnotations(required_flags, forbidden_flags);
    });
}

int pdf100_copy_page(qpdf_data to, qpdf_data from, int from_index, int at)
{
    return guarded([&] {
        QPDFPageDocumentHelper to_pages(*to->qpdf);
        auto source = QPDFPageDocumentHelper(*from->qpdf).getAllPages().at(static_cast<size_t>(from_index));
        bool same = to->qpdf.get() == from->qpdf.get();
        auto page = same ? source.shallowCopyPage() : source;
        auto existing = to_pages.getAllPages();
        size_t index = existing.size();
        if (at < 0 || static_cast<size_t>(at) >= existing.size()) {
            to_pages.addPage(page, false);
        } else {
            index = static_cast<size_t>(at);
            to_pages.addPageAt(page, true, existing.at(index));
        }
        auto added = to_pages.getAllPages().at(index);
        QPDFAcroFormDocumentHelper to_form(*to->qpdf);
        QPDFAcroFormDocumentHelper from_form(*from->qpdf);
        to_form.fixCopiedAnnotations(added.getObjectHandle(), source.getObjectHandle(), from_form);
    });
}

int pdf100_coalesce_contents(qpdf_data q, int page_index)
{
    return guarded([&] {
        QPDFPageDocumentHelper(*q->qpdf).getAllPages().at(static_cast<size_t>(page_index)).coalesceContentStreams();
    });
}

qpdf_oh pdf100_page_as_xobject(qpdf_data to, qpdf_data from, int page_index)
{
    qpdf_oh result = 0;
    guarded([&] {
        auto page = QPDFPageDocumentHelper(*from->qpdf).getAllPages().at(static_cast<size_t>(page_index));
        auto xobject = page.getFormXObjectForPage();
        if (to->qpdf.get() != from->qpdf.get()) {
            xobject = to->qpdf->copyForeignObject(xobject);
        }
        result = store(to, xobject);
    });
    return result;
}

int pdf100_remove_unreferenced_resources(qpdf_data q, int page_index)
{
    return guarded([&] {
        QPDFPageDocumentHelper(*q->qpdf).getAllPages().at(static_cast<size_t>(page_index)).removeUnreferencedResources();
    });
}

int pdf100_writer_max_compression(qpdf_data q)
{
    return guarded([&] {
        Pl_Flate::setCompressionLevel(9);
        q->qpdf_writer->setRecompressFlate(true);
    });
}

int pdf100_select_pages(qpdf_data q, int const* order, size_t count)
{
    return guarded([&] {
        q->qpdf->pushInheritedAttributesToPage();
        QPDFPageDocumentHelper pages(*q->qpdf);
        auto originals = pages.getAllPages();
        for (auto& page: originals) {
            pages.removePage(page);
        }
        std::set<int> used;
        QPDFAcroFormDocumentHelper form(*q->qpdf);
        for (size_t i = 0; i < count; ++i) {
            auto& source = originals.at(static_cast<size_t>(order[i]));
            if (used.insert(order[i]).second) {
                // The original page object goes back in, so links and bookmarks to it keep working.
                pages.addPage(source, false);
            } else {
                auto copy = source.shallowCopyPage();
                pages.addPage(copy, false);
                form.fixCopiedAnnotations(copy.getObjectHandle(), source.getObjectHandle(), form);
            }
        }
    });
}
}
