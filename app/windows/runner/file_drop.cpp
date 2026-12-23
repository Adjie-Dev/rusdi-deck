#include "file_drop.h"

#include <shellapi.h>

#include <utility>

#include "utils.h"

namespace {

FORMATETC FileFormat() {
  return {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
}

std::vector<std::string> PathsIn(IDataObject* data) {
  std::vector<std::string> paths;
  FORMATETC format = FileFormat();
  STGMEDIUM medium = {};
  if (FAILED(data->GetData(&format, &medium))) {
    return paths;
  }
  HDROP files = static_cast<HDROP>(medium.hGlobal);
  const UINT count = DragQueryFileW(files, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < count; i++) {
    std::wstring path(DragQueryFileW(files, i, nullptr, 0) + 1, L'\0');
    DragQueryFileW(files, i, path.data(), static_cast<UINT>(path.size()));
    paths.push_back(Utf8FromUtf16(path.c_str()));
  }
  ReleaseStgMedium(&medium);
  return paths;
}

}  // namespace

FileDrop::FileDrop(HWND window, Listener listener)
    : window_(window), listener_(std::move(listener)) {
  RegisterDragDrop(window_, this);
}

void FileDrop::Stop() {
  RevokeDragDrop(window_);
  listener_ = nullptr;
}

IFACEMETHODIMP FileDrop::QueryInterface(REFIID id, void** object) {
  if (id != IID_IUnknown && id != IID_IDropTarget) {
    *object = nullptr;
    return E_NOINTERFACE;
  }
  *object = static_cast<IDropTarget*>(this);
  AddRef();
  return S_OK;
}

IFACEMETHODIMP_(ULONG) FileDrop::AddRef() {
  return InterlockedIncrement(&references_);
}

IFACEMETHODIMP_(ULONG) FileDrop::Release() {
  const LONG left = InterlockedDecrement(&references_);
  if (left == 0) {
    delete this;
  }
  return left;
}

IFACEMETHODIMP FileDrop::DragEnter(IDataObject* data, DWORD keys, POINTL point,
                                   DWORD* effect) {
  FORMATETC format = FileFormat();
  files_ = data->QueryGetData(&format) == S_OK;
  last_ = {-1, -1};
  return DragOver(keys, point, effect);
}

IFACEMETHODIMP FileDrop::DragOver(DWORD keys, POINTL point, DWORD* effect) {
  *effect = files_ ? (*effect & (DROPEFFECT_COPY | DROPEFFECT_LINK)) : DROPEFFECT_NONE;
  if (*effect & DROPEFFECT_COPY) {
    *effect = DROPEFFECT_COPY;
  }
  const POINT local = Local(point);
  // Windows repeats this many times per second even when the mouse is still.
  if (files_ && listener_ && (local.x != last_.x || local.y != last_.y)) {
    last_ = local;
    listener_("drag_over", local, {});
  }
  return S_OK;
}

IFACEMETHODIMP FileDrop::DragLeave() {
  if (files_ && listener_) {
    listener_("drag_left", {}, {});
  }
  return S_OK;
}

IFACEMETHODIMP FileDrop::Drop(IDataObject* data, DWORD keys, POINTL point,
                              DWORD* effect) {
  const std::vector<std::string> paths = PathsIn(data);
  *effect = paths.empty() ? DROPEFFECT_NONE : DROPEFFECT_COPY;
  if (listener_) {
    listener_(paths.empty() ? "drag_left" : "dropped", Local(point), paths);
  }
  return S_OK;
}

POINT FileDrop::Local(POINTL point) const {
  POINT local = {point.x, point.y};
  ScreenToClient(window_, &local);
  return local;
}
