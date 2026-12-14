#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Bends the background art as a tap's wave passes. `time` is seconds since the
// tap; the wave front travels at `speed` points per second, so a pixel starts
// moving when the ring drawn by SOBurst reaches it.
[[ stitchable ]]
half4 SORipple(float2 position, SwiftUI::Layer layer, float2 origin, float time,
               float amplitude, float frequency, float decay, float speed) {
    float2 offset = position - origin;
    float distance = length(offset);
    float local = max(0.0, time - distance / speed);
    float amount = amplitude * sin(frequency * local) * exp(-decay * local);
    float2 direction = distance > 0.001 ? offset / distance : float2(0.0, 0.0);
    half4 color = layer.sample(position + amount * direction);
    // The crest catches the light.
    color.rgb += half3(0.25 * (amount / max(amplitude, 0.001))) * color.a;
    return color;
}
