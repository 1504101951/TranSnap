#include "mcp_peer.h"

#include <algorithm>
#include <locale>

namespace mcp {

bool MatchesPipePeer(const PipePeer& expected, const PipePeer& connected) {
  if (expected.sid != connected.sid || expected.session != connected.session) return false;
  const auto image = std::filesystem::canonical(connected.image);
  const auto name = image.filename().wstring();
  const auto required = expected.image.filename().wstring();
  const auto& ascii = std::use_facet<std::ctype<wchar_t>>(std::locale::classic());
  return std::equal(name.begin(), name.end(), required.begin(), required.end(),
                    [&ascii](wchar_t a, wchar_t b) { return ascii.toupper(a) == ascii.toupper(b); }) &&
         std::filesystem::equivalent(expected.image.parent_path(), image.parent_path()) &&
         std::filesystem::equivalent(expected.image, image);
}

}
