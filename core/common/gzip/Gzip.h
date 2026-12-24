#pragma once
#include "common/Base.h"
JL_BEGIN
Result<Bytes> deflateZlib(ByteView data, int level);
Result<Bytes> inflateZlib(ByteView data, std::size_t maxBytes);    // the limit guards against a damaged or hostile file
JL_END
