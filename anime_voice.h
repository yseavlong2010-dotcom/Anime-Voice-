// Phiên bản V4.1 - Đã rà soát & tối ưu chuẩn C/C++
#ifndef ANIME_VOICE_H
#define ANIME_VOICE_H

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    float pitch_shift;    // Ép kiểu giọng (Cao/Thấp)
    float brightness;     // Độ trong trẻo (Clarity)
    float reverb_level;   // Vang 3D
    float pre_amp;        // Độ nhạy Micro (Input Gain)
    float volume_boost;   // Master Out (Độ to cuối)
    float noise_gate;     // Gate cắt ồn
    float chorus_depth;   // LFO làm rung giọng 
    bool enable_soft_clip;// Saturation (Làm rè)
} AnimeVoiceParams;

typedef struct AnimeVoiceState AnimeVoiceState;

AnimeVoiceState* anime_voice_create(int sample_rate);
uint32_t anime_voice_process(AnimeVoiceState* state,
                             const float *input,
                             uint32_t input_frames,
                             float *output,
                             uint32_t output_capacity,
                             const AnimeVoiceParams *params);
void anime_voice_destroy(AnimeVoiceState* state);
const char *anime_voice_version(void);

#ifdef __cplusplus
}
#endif
#endif // ANIME_VOICE_H