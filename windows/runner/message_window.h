#ifndef RUNNER_MESSAGE_WINDOW_H_
#define RUNNER_MESSAGE_WINDOW_H_

#include <string>

namespace message_window {

void Show(const std::wstring& title, const std::wstring& message, const std::wstring& button,
          bool dark);

}

#endif
