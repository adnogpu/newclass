#ifndef RUNNER_CAPTCHA_OCR_H_
#define RUNNER_CAPTCHA_OCR_H_

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

struct CaptchaOcrImpl;

// On-device arithmetic captcha reader for the NUSTTI CAS login. Uses the same
// ddddocr ONNX model and ONNX Runtime version as the Android client.
class CaptchaOcr {
 public:
  CaptchaOcr();
  ~CaptchaOcr();
  CaptchaOcr(const CaptchaOcr&) = delete;
  CaptchaOcr& operator=(const CaptchaOcr&) = delete;

  // Decodes a PNG image and returns the raw CRNN transcription.
  // Returns false and fills |error| when the runtime or model is unavailable.
  bool Recognize(const std::vector<uint8_t>& image, std::string* text,
                 std::string* error);

 private:
  std::unique_ptr<CaptchaOcrImpl> impl_;
};

#endif  // RUNNER_CAPTCHA_OCR_H_
