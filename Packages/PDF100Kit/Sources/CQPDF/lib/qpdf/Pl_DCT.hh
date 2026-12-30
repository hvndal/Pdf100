// PDF 100: JPEG decoding is done by ImageIO, so qpdf's libjpeg pipeline is replaced by a stub.
#ifndef PL_DCT_HH
#define PL_DCT_HH
#include <qpdf/Pipeline.hh>
#include <stdexcept>
class Pl_DCT: public Pipeline
{
  public:
    Pl_DCT(char const* identifier, Pipeline* next) : Pipeline(identifier, next) {}
    void write(unsigned char const*, size_t) override { throw std::runtime_error("JPEG data is not decoded here"); }
    void finish() override { if (next()) { next()->finish(); } }
    static void setMemoryLimit(long) {}
    static void setScanLimit(int) {}
    static void setThrowOnCorruptData(bool) {}
};
#endif
