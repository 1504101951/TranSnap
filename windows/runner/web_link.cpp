#include "web_link.h"

#include <algorithm>
#include <cctype>

namespace web_link {

bool IsOpenable(const std::string& url) {
  const size_t separator = url.find("://");
  if (separator == std::string::npos) {
    return false;
  }
  std::string scheme = url.substr(0, separator);
  std::transform(scheme.begin(), scheme.end(), scheme.begin(),
                 [](unsigned char character) { return static_cast<char>(std::tolower(character)); });
  if (scheme != "http" && scheme != "https") {
    return false;
  }
  const size_t host = separator + 3;
  return host < url.size() && url.find_first_of("/?#:", host) != host;
}

}
