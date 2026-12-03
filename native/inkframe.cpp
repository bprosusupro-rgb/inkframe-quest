#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include "stable-diffusion.h"

#include <atomic>
#include <cstring>
#include <memory>
#include <mutex>
#include <vector>

namespace {

using namespace godot;

class InkframeEngine : public RefCounted {
    GDCLASS(InkframeEngine, RefCounted)

    std::mutex context_mutex;
    sd_ctx_t *active_context = nullptr;
    bool cancelled = false;
    std::atomic<int> sampling_step{-1};

    static Dictionary error(const String &fallback) {
        const char *details = sd_get_last_error();
        Dictionary response;
        response["error"] = details && details[0] ? String::utf8(details) : fallback;
        return response;
    }

    static void report_progress(const sd_generation_progress_t *progress, void *instance) {
        if (progress->stage && std::strcmp(progress->stage, "sampling") == 0) {
            static_cast<InkframeEngine *>(instance)->sampling_step.store(
                static_cast<int>(progress->completed), std::memory_order_relaxed);
        }
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("prepare"), &InkframeEngine::prepare);
        ClassDB::bind_method(D_METHOD("cancel"), &InkframeEngine::cancel);
        ClassDB::bind_method(D_METHOD("get_sampling_step"), &InkframeEngine::get_sampling_step);
        ClassDB::bind_method(D_METHOD("render", "checkpoint", "prompt", "negative", "width",
                                    "height", "seed", "steps", "guidance", "settings"), &InkframeEngine::render);
    }

public:
    void prepare() {
        const std::lock_guard<std::mutex> lock(context_mutex);
        cancelled = false;
        sampling_step.store(-1, std::memory_order_relaxed);
    }

    void cancel() {
        const std::lock_guard<std::mutex> lock(context_mutex);
        cancelled = true;
        if (active_context) {
            sd_cancel_generation(active_context, SD_CANCEL_ALL);
        }
    }

    int get_sampling_step() const {
        return sampling_step.load(std::memory_order_relaxed);
    }

    Dictionary render(const String &checkpoint, const String &prompt, const String &negative,
                      int width, int height, int64_t seed, int steps, double guidance,
                      const Dictionary &settings) {
        using Options = std::unique_ptr<sd_opt_t, decltype(&sd_opt_free)>;
        Options model_options(sd_ctx_opt_create(), sd_opt_free);
        Options image_options(sd_img_gen_opt_create(), sd_opt_free);
        const String sampler = settings.get("sampler", "euler_a");
        const String scheduler = settings.get("scheduler", "auto");
        if (!model_options || !image_options ||
            sd_opt_set_string(model_options.get(), "model_path", checkpoint.utf8().get_data()) ||
            sd_opt_set_string(model_options.get(), "backend", "cpu") ||
            sd_opt_set_int(model_options.get(), "n_threads", 4) ||
            sd_opt_set_bool(model_options.get(), "enable_mmap", true) ||
            sd_opt_set_bool(model_options.get(), "diffusion_flash_attn", true) ||
            sd_opt_set_bool(model_options.get(), "run_once", true) ||
            sd_opt_set_string(image_options.get(), "prompt", prompt.utf8().get_data()) ||
            sd_opt_set_string(image_options.get(), "negative_prompt", negative.utf8().get_data()) ||
            sd_opt_set_int(image_options.get(), "width", width) ||
            sd_opt_set_int(image_options.get(), "height", height) ||
            sd_opt_set_int(image_options.get(), "seed", seed) ||
            sd_opt_set_int(image_options.get(), "sample.steps", steps) ||
            sd_opt_set_string(image_options.get(), "sample.method", sampler.utf8().get_data()) ||
            sd_opt_set_string(image_options.get(), "sample.scheduler", scheduler.utf8().get_data()) ||
            sd_opt_set_float(image_options.get(), "sample.guidance.txt_cfg", guidance) ||
            sd_opt_set_bool(image_options.get(), "vae_tiling.enabled", true)) {
            return error("Couldn’t configure the renderer.");
        }

        const Array adapters = settings.get("adapters", Array());
        std::vector<CharString> adapter_paths;
        std::vector<sd_lora_t> loras;
        adapter_paths.reserve(adapters.size());
        loras.reserve(adapters.size());
        for (int64_t index = 0; index < adapters.size(); ++index) {
            const Dictionary adapter = adapters[index];
            const String path = adapter["path"];
            adapter_paths.push_back(path.utf8());
            loras.push_back({false, float(double(adapter["strength"])), adapter_paths.back().get_data()});
        }
        if (!loras.empty() && sd_opt_set_loras(image_options.get(), "loras", loras.data(), loras.size())) {
            return error("Couldn’t configure the selected LoRAs.");
        }

        sd_ctx_t *raw_context = nullptr;
        if (sd_ctx_create(model_options.get(), &raw_context) != SD_STATUS_OK || !raw_context) {
            return error("Couldn’t start the renderer.");
        }
        const std::unique_ptr<sd_ctx_t, decltype(&sd_ctx_free)> context(raw_context, sd_ctx_free);
        sd_set_generation_progress_callback(context.get(), report_progress, this);
        {
            const std::lock_guard<std::mutex> lock(context_mutex);
            if (cancelled) {
                Dictionary response;
                response["cancelled"] = true;
                return response;
            }
            active_context = context.get();
        }

        sd_result_t *raw_result = nullptr;
        const sd_status_t status = sd_generate_image(context.get(), image_options.get(), &raw_result);
        bool user_cancelled;
        {
            const std::lock_guard<std::mutex> lock(context_mutex);
            active_context = nullptr;
            user_cancelled = cancelled;
        }
        const std::unique_ptr<sd_result_t, decltype(&sd_result_free)> result(raw_result, sd_result_free);
        if (user_cancelled || status == SD_STATUS_CANCELLED) {
            Dictionary response;
            response["cancelled"] = true;
            return response;
        }
        if (status != SD_STATUS_OK || !result) {
            return error("Couldn’t generate an image with this checkpoint.");
        }

        const sd_tensor_t *image = sd_result_get_image(result.get(), 0);
        if (!image || sd_tensor_type(image) != SD_TENSOR_U8 || sd_tensor_rank(image) != 3 ||
            sd_tensor_dim(image, 0) != 3 || sd_tensor_dim(image, 1) != width ||
            sd_tensor_dim(image, 2) != height || sd_tensor_byte_size(image) !=
                static_cast<size_t>(width) * static_cast<size_t>(height) * 3u) {
            return error("The renderer returned an unexpected image format.");
        }

        PackedByteArray pixels;
        if (pixels.resize(sd_tensor_byte_size(image)) != OK) {
            return error("Couldn’t allocate memory for the image.");
        }
        std::memcpy(pixels.ptrw(), sd_tensor_data(image), pixels.size());
        Dictionary response;
        response["pixels"] = pixels;
        return response;
    }
};

void initialize(ModuleInitializationLevel level) {
    if (level == MODULE_INITIALIZATION_LEVEL_SCENE) {
        GDREGISTER_CLASS(InkframeEngine);
    }
}

void terminate(ModuleInitializationLevel) {}

} // namespace

extern "C" GDExtensionBool GDE_EXPORT inkframe_init(
    GDExtensionInterfaceGetProcAddress get_proc_address,
    GDExtensionClassLibraryPtr library,
    GDExtensionInitialization *initialization) {
    godot::GDExtensionBinding::InitObject init(get_proc_address, library, initialization);
    init.register_initializer(initialize);
    init.register_terminator(terminate);
    init.set_minimum_library_initialization_level(godot::MODULE_INITIALIZATION_LEVEL_SCENE);
    return init.init();
}
