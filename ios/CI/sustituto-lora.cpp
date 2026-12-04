// La biblioteca estática de ONNX Runtime 1.20.2 que baja el CI no trae los adaptadores LoRA, pero su API los
// referencia. SpaceMusic (voz Supertonic) no los usa: estas versiones vacías solo permiten enlazar. Si algo las
// llamara, la app se detendría (no deberían llamarse nunca).
#include <cstddef>
#include <cstdlib>
#include <filesystem>

namespace gsl { template <class Elemento, std::size_t Extension> class span {}; }
namespace onnxruntime { namespace adapters {
struct Parameter;
namespace utils {
void ValidateAndGetAdapterFromBytes(gsl::span<const unsigned char, static_cast<std::size_t>(-1)>) { std::abort(); }
void MemoryMapAdapterFile(const std::filesystem::path&) { std::abort(); }
void CreateOrtValueOverLoraParameter(const Parameter&) { std::abort(); }
} } }
