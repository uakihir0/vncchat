#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

/// Soft light along the edges of the remote screen while the AI agent operates it.
/// Slowly drifting cool colours, a gentle breath and a faint sweep; output is premultiplied.
[[ stitchable ]] half4 agentGlow(float2 position, half4 color, float2 size, float time, float edgeWidth) {
    float edge = min(min(position.x, size.x - position.x), min(position.y, size.y - position.y));
    float glow = exp(-max(edge, 0.0) / edgeWidth);

    // Colour drifts around the frame.
    float2 centre = position - size * 0.5;
    float angle = atan2(centre.y / max(size.y, 1.0), centre.x / max(size.x, 1.0));
    float a = 0.5 + 0.5 * sin(angle * 2.0 + time * 0.7);
    float b = 0.5 + 0.5 * sin(angle * 3.0 - time * 0.9 + 1.7);
    half3 blue = half3(0.36, 0.56, 1.00);
    half3 violet = half3(0.62, 0.46, 1.00);
    half3 teal = half3(0.32, 0.82, 0.88);
    half3 tint = mix(mix(blue, violet, half(a)), teal, half(b * 0.45));

    // A brighter arc that travels around the frame, so it reads as "working".
    float travel = 0.5 + 0.5 * cos(angle - time * 1.1);
    float breathe = 0.82 + 0.18 * sin(time * 1.5);
    float alpha = glow * (0.28 + 0.30 * pow(travel, 6.0)) * breathe;

    // A barely visible band of light sweeping down the screen.
    float span = size.y + 360.0;
    float sweepY = fmod(time * 70.0, span) - 180.0;
    float sweep = exp(-pow((position.y - sweepY) / 140.0, 2.0)) * 0.035;

    alpha = clamp(alpha + sweep, 0.0, 0.7);
    return half4(tint * half(alpha), half(alpha));
}
