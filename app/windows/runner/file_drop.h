#ifndef RUNNER_FILE_DROP_H_
#define RUNNER_FILE_DROP_H_

#include <oleidl.h>
#include <windows.h>

#include <functional>
#include <string>
#include <vector>

// Accepts files dragged from Explorer onto a window.
class FileDrop : public IDropTarget {
 public:
  // |point| is in physical pixels, relative to the window.
  using Listener = std::function<void(const char* event, POINT point,
                                      const std::vector<std::string>& paths)>;

  FileDrop(HWND window, Listener listener);
  virtual ~FileDrop() = default;

  // Stops listening. Must be called before the window is destroyed.
  void Stop();

  // IUnknown:
  IFACEMETHODIMP QueryInterface(REFIID id, void** object) override;
  IFACEMETHODIMP_(ULONG) AddRef() override;
  IFACEMETHODIMP_(ULONG) Release() override;

  // IDropTarget:
  IFACEMETHODIMP DragEnter(IDataObject* data, DWORD keys, POINTL point,
                           DWORD* effect) override;
  IFACEMETHODIMP DragOver(DWORD keys, POINTL point, DWORD* effect) override;
  IFACEMETHODIMP DragLeave() override;
  IFACEMETHODIMP Drop(IDataObject* data, DWORD keys, POINTL point,
                      DWORD* effect) override;

 private:
  POINT Local(POINTL point) const;

  HWND window_;
  Listener listener_;
  LONG references_ = 1;
  bool files_ = false;
  POINT last_ = {};
};

#endif  // RUNNER_FILE_DROP_H_
