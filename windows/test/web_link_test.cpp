#include "web_link.h"

#include <gtest/gtest.h>

TEST(WebLink, AcceptsOnlyHttpLinksWithHost) {
  EXPECT_TRUE(web_link::IsOpenable("https://example.com/a"));
  EXPECT_TRUE(web_link::IsOpenable("HTTP://EXAMPLE.COM"));
  for (const char* url : {"https://", "https:///a", "example.com", "file:///etc/hosts",
                          "javascript:alert(1)", "tel:10086", ""}) {
    EXPECT_FALSE(web_link::IsOpenable(url)) << url;
  }
}
