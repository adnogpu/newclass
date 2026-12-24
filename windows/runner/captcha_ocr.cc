#include "captcha_ocr.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif

#include <objbase.h>
#include <wincodec.h>
#include <windows.h>
#include <wrl/client.h>

#include <algorithm>
#include <cmath>
#include <fstream>
#include <iterator>
#include <mutex>
#include <string>
#include <utility>
#include <vector>

#include "onnxruntime_c_api.h"

namespace {

using Microsoft::WRL::ComPtr;

constexpr int kTargetHeight = 64;
constexpr size_t kMaxImageBytes = 4 * 1024 * 1024;

std::wstring ExecutableDirectory() {
  std::wstring path(MAX_PATH, L'\0');
  for (;;) {
    const DWORD length =
        GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size()));
    if (length == 0) return {};
    if (length < path.size()) {
      path.resize(length);
      break;
    }
    path.resize(path.size() * 2);
  }
  const size_t slash = path.find_last_of(L"\\/");
  return slash == std::wstring::npos ? std::wstring()
                                     : path.substr(0, slash + 1);
}

std::vector<uint8_t> ReadFileBytes(const std::wstring& path) {
  std::ifstream file(path, std::ios::binary);
  if (!file) return {};
  return std::vector<uint8_t>(std::istreambuf_iterator<char>(file),
                              std::istreambuf_iterator<char>());
}

// One UTF-8 encoded code point per class, matching the Android Charset array.
// The bundled model charset only contains BMP characters.
std::vector<std::string> DecodeCharset(const std::vector<uint8_t>& bytes) {
  std::vector<std::string> chars;
  const std::string text(bytes.begin(), bytes.end());
  size_t index = 0;
  while (index < text.size()) {
    const unsigned char lead = static_cast<unsigned char>(text[index]);
    size_t length = 1;
    if ((lead & 0xF8) == 0xF0) {
      length = 4;
    } else if ((lead & 0xF0) == 0xE0) {
      length = 3;
    } else if ((lead & 0xE0) == 0xC0) {
      length = 2;
    }
    if (index + length > text.size()) break;
    chars.push_back(text.substr(index, length));
    index += length;
  }
  return chars;
}

bool OrtOk(const OrtApi* api, OrtStatus* status, std::string* error) {
  if (status == nullptr) return true;
  const char* message = api->GetErrorMessage(status);
  if (error != nullptr) *error = message ? message : "ONNX Runtime error";
  api->ReleaseStatus(status);
  return false;
}

// Decodes PNG bytes into a 64-pixel-high grayscale tensor matching the
// preprocessing used by the Android CaptchaOcrEngine.
bool DecodeGrayscale(const std::vector<uint8_t>& image, int* width, int* height,
                     std::vector<float>* out) {
  ComPtr<IWICImagingFactory> factory;
  HRESULT hr = CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory));
  if (FAILED(hr)) return false;

  ComPtr<IWICStream> stream;
  if (FAILED(factory->CreateStream(&stream))) return false;
  if (FAILED(stream->InitializeFromMemory(
          const_cast<BYTE*>(image.data()), static_cast<DWORD>(image.size()))))
    return false;

  ComPtr<IWICBitmapDecoder> decoder;
  if (FAILED(factory->CreateDecoderFromStream(
          stream.Get(), nullptr, WICDecodeMetadataCacheOnLoad, &decoder)))
    return false;

  ComPtr<IWICBitmapFrameDecode> frame;
  if (FAILED(decoder->GetFrame(0, &frame))) return false;

  UINT source_width = 0;
  UINT source_height = 0;
  if (FAILED(frame->GetSize(&source_width, &source_height)) ||
      source_width == 0 || source_height == 0 || source_width > 4096 ||
      source_height > 4096)
    return false;

  ComPtr<IWICFormatConverter> converter;
  if (FAILED(factory->CreateFormatConverter(&converter))) return false;
  if (FAILED(converter->Initialize(frame.Get(), GUID_WICPixelFormat32bppRGBA,
                                   WICBitmapDitherTypeNone, nullptr, 0.0,
                                   WICBitmapPaletteTypeCustom)))
    return false;

  const uint64_t stride = static_cast<uint64_t>(source_width) * 4;
  const uint64_t size = stride * source_height;
  if (size > 64u * 1024u * 1024u) return false;
  std::vector<uint8_t> rgba(static_cast<size_t>(size));
  if (FAILED(converter->CopyPixels(nullptr, static_cast<UINT>(stride),
                                   static_cast<UINT>(size), rgba.data())))
    return false;

  const int sw = static_cast<int>(source_width);
  const int sh = static_cast<int>(source_height);
  std::vector<float> gray(static_cast<size_t>(sw) * sh);
  for (size_t i = 0; i < gray.size(); ++i) {
    const uint8_t* pixel = &rgba[i * 4];
    gray[i] =
        (0.299f * pixel[0] + 0.587f * pixel[1] + 0.114f * pixel[2]) / 255.0f;
  }

  const int tw = std::max(8, static_cast<int>(std::lround(sw * 64.0 / sh)));
  const int th = kTargetHeight;
  out->assign(static_cast<size_t>(tw) * th, 0.0f);
  for (int y = 0; y < th; ++y) {
    float sy = (y + 0.5f) * sh / th - 0.5f;
    sy = std::clamp(sy, 0.0f, static_cast<float>(sh - 1));
    const int y0 = static_cast<int>(sy);
    const int y1 = std::min(y0 + 1, sh - 1);
    const float fy = sy - y0;
    for (int x = 0; x < tw; ++x) {
      float sx = (x + 0.5f) * sw / tw - 0.5f;
      sx = std::clamp(sx, 0.0f, static_cast<float>(sw - 1));
      const int x0 = static_cast<int>(sx);
      const int x1 = std::min(x0 + 1, sw - 1);
      const float fx = sx - x0;
      const float top = gray[y0 * sw + x0] * (1 - fx) + gray[y0 * sw + x1] * fx;
      const float bottom =
          gray[y1 * sw + x0] * (1 - fx) + gray[y1 * sw + x1] * fx;
      (*out)[y * tw + x] = top * (1 - fy) + bottom * fy;
    }
  }
  *width = tw;
  *height = th;
  return true;
}

}  // namespace

struct CaptchaOcrImpl {
  std::mutex mutex;
  HMODULE module = nullptr;
  const OrtApi* api = nullptr;
  OrtEnv* env = nullptr;
  OrtSession* session = nullptr;
  std::vector<std::string> charset;
};

CaptchaOcr::CaptchaOcr() : impl_(std::make_unique<CaptchaOcrImpl>()) {}

CaptchaOcr::~CaptchaOcr() {
  if (impl_ == nullptr) return;
  if (impl_->session != nullptr && impl_->api != nullptr) {
    impl_->api->ReleaseSession(impl_->session);
  }
  if (impl_->env != nullptr && impl_->api != nullptr) {
    impl_->api->ReleaseEnv(impl_->env);
  }
}

bool CaptchaOcr::Recognize(const std::vector<uint8_t>& image, std::string* text,
                           std::string* error) {
  if (text == nullptr || error == nullptr) return false;
  text->clear();
  error->clear();
  if (image.empty() || image.size() > kMaxImageBytes) {
    *error = "Invalid captcha image";
    return false;
  }

  std::lock_guard<std::mutex> lock(impl_->mutex);
  const OrtApi* api = impl_->api;

  if (api == nullptr || impl_->session == nullptr) {
    const std::wstring directory = ExecutableDirectory();
    if (directory.empty()) {
      *error = "Application path unavailable";
      return false;
    }
    if (impl_->api == nullptr) {
      impl_->module = LoadLibraryW((directory + L"onnxruntime.dll").c_str());
      if (impl_->module == nullptr) {
        *error = "onnxruntime.dll missing";
        return false;
      }
      using GetApiBase = const OrtApiBase*(ORT_API_CALL*)();
      auto get_api_base = reinterpret_cast<GetApiBase>(
          reinterpret_cast<void*>(GetProcAddress(impl_->module, "OrtGetApiBase")));
      if (get_api_base == nullptr) {
        *error = "onnxruntime.dll invalid";
        return false;
      }
      const OrtApiBase* base = get_api_base();
      api = base != nullptr ? base->GetApi(ORT_API_VERSION) : nullptr;
      if (api == nullptr) {
        *error = "ONNX Runtime API version mismatch";
        return false;
      }
      impl_->api = api;
    }
    api = impl_->api;
    if (impl_->env == nullptr) {
      if (!OrtOk(api,
                 api->CreateEnv(ORT_LOGGING_LEVEL_ERROR, "newclass-captcha",
                                &impl_->env),
                 error)) {
        return false;
      }
    }
    if (impl_->charset.empty()) {
      const std::wstring charset_path = directory + L"data\\captcha\\charset.txt";
      impl_->charset = DecodeCharset(ReadFileBytes(charset_path));
      if (impl_->charset.empty()) {
        *error = "Captcha charset missing";
        return false;
      }
    }
    const std::wstring model_path = directory + L"data\\captcha\\ddddocr.onnx";
    const std::vector<uint8_t> model = ReadFileBytes(model_path);
    if (model.empty()) {
      *error = "Captcha model missing";
      return false;
    }
    OrtSessionOptions* options = nullptr;
    if (!OrtOk(api, api->CreateSessionOptions(&options), error)) return false;
    const bool configured =
        OrtOk(api, api->SetIntraOpNumThreads(options, 2), error) &&
        OrtOk(api,
              api->SetSessionGraphOptimizationLevel(options, ORT_ENABLE_ALL),
              error);
    const bool created =
        configured &&
        OrtOk(api,
              api->CreateSession(impl_->env, model_path.c_str(), options,
                                 &impl_->session),
              error);
    api->ReleaseSessionOptions(options);
    if (!created || impl_->session == nullptr) {
      if (impl_->session != nullptr) {
        api->ReleaseSession(impl_->session);
        impl_->session = nullptr;
      }
      return false;
    }
  }

  int width = 0;
  int height = 0;
  std::vector<float> input_data;
  const HRESULT init = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  bool decoded = false;
  if (SUCCEEDED(init) || init == RPC_E_CHANGED_MODE) {
    decoded = DecodeGrayscale(image, &width, &height, &input_data);
  }
  if (init == S_OK || init == S_FALSE) CoUninitialize();
  if (!decoded || width <= 0 || height != kTargetHeight) {
    *error = "Captcha image decode failed";
    return false;
  }

  bool ok = false;
  OrtMemoryInfo* memory_info = nullptr;
  OrtValue* input = nullptr;
  OrtValue* output = nullptr;
  OrtTensorTypeAndShapeInfo* output_info = nullptr;
  OrtAllocator* allocator = nullptr;
  char* output_name = nullptr;
  const char* input_names[] = {"input1"};

  do {
    if (!OrtOk(api,
               api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault,
                                        &memory_info),
               error))
      break;
    const int64_t shape[] = {1, 1, height, width};
    if (!OrtOk(api,
               api->CreateTensorWithDataAsOrtValue(
                   memory_info, input_data.data(),
                   input_data.size() * sizeof(float), shape, 4,
                   ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &input),
               error))
      break;

    if (!OrtOk(api, api->GetAllocatorWithDefaultOptions(&allocator), error))
      break;
    size_t output_count = 0;
    if (!OrtOk(api, api->SessionGetOutputCount(impl_->session, &output_count),
               error))
      break;
    if (output_count != 1) {
      *error = "Unexpected captcha model outputs";
      break;
    }
    if (!OrtOk(api,
               api->SessionGetOutputName(impl_->session, 0, allocator,
                                         &output_name),
               error))
      break;

    const char* output_names[] = {output_name};
    const OrtValue* inputs[] = {input};
    if (!OrtOk(api,
               api->Run(impl_->session, nullptr, input_names, inputs, 1,
                        output_names, 1, &output),
               error))
      break;

    if (!OrtOk(api, api->GetTensorTypeAndShape(output, &output_info), error))
      break;
    size_t dimensions_count = 0;
    if (!OrtOk(api, api->GetDimensionsCount(output_info, &dimensions_count),
               error))
      break;
    if (dimensions_count != 3) {
      *error = "Unexpected captcha output shape";
      break;
    }
    int64_t dimensions[3] = {0, 0, 0};
    if (!OrtOk(api, api->GetDimensions(output_info, dimensions, 3), error))
      break;
    const int64_t sequence = dimensions[0];
    const int64_t classes = dimensions[2];
    const int64_t stride = dimensions[1] * dimensions[2];
    if (sequence <= 0 || classes <= 0 || stride <= 0 || sequence > 4096 ||
        classes > 100000 || stride > 100000) {
      *error = "Unexpected captcha output dimensions";
      break;
    }
    float* values = nullptr;
    if (!OrtOk(api, api->GetTensorMutableData(output,
                                              reinterpret_cast<void**>(&values)),
               error))
      break;

    std::string result;
    int64_t previous = -1;
    for (int64_t step = 0; step < sequence; ++step) {
      const float* scores = values + step * stride;
      int64_t best_index = 0;
      float best_score = -3.402823466e+38f;
      for (int64_t class_index = 0; class_index < classes; ++class_index) {
        const float score = scores[class_index];
        if (score > best_score) {
          best_score = score;
          best_index = class_index;
        }
      }
      if (best_index != 0 && best_index != previous &&
          static_cast<size_t>(best_index) < impl_->charset.size()) {
        result += impl_->charset[static_cast<size_t>(best_index)];
      }
      previous = best_index;
    }
    *text = std::move(result);
    ok = true;
  } while (false);

  if (output != nullptr) api->ReleaseValue(output);
  if (output_info != nullptr) api->ReleaseTensorTypeAndShapeInfo(output_info);
  if (output_name != nullptr && allocator != nullptr) {
    api->AllocatorFree(allocator, output_name);
  }
  if (input != nullptr) api->ReleaseValue(input);
  if (memory_info != nullptr) api->ReleaseMemoryInfo(memory_info);
  return ok;
}
