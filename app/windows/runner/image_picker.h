#ifndef RUNNER_IMAGE_PICKER_H_
#define RUNNER_IMAGE_PICKER_H_

#include <flutter/binary_messenger.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

// Registers inspiration.editor and drag-and-drop. The shared inspiration.native
// channel is owned by FlutterWindow, which forwards pickImage here.
void RegisterImagePicker(flutter::BinaryMessenger* messenger, HWND owner);
bool HandleImagePickerCall(HWND owner, const flutter::MethodCall<>& call,
                           std::unique_ptr<flutter::MethodResult<>>& result);
void HandleEditorImageDrop(flutter::BinaryMessenger* messenger, HWND owner,
                           WPARAM drop);

#endif  // RUNNER_IMAGE_PICKER_H_
