#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
using namespace metal;
[[visible]]
void daylight(realitykit::surface_parameters params) {
    constexpr sampler cloth(coord::normalized, address::repeat, filter::linear, mip_filter::linear);
    constexpr sampler fixedSun(coord::normalized, address::clamp_to_zero, filter::linear);
    float2 uv = params.geometry().uv0();
    float3 p = params.geometry().world_position();
    float4 control = params.uniforms().custom_parameter();
    half3 albedo = half3(control.rgb);
    albedo *= params.textures().base_color().sample(cloth, float2(uv.x,1.0-uv.y)).rgb;
    float2 st = float2((-p.z-.063*p.x+.5)/7.,(p.y-.44*p.x+2.2)/5.);
    half sun = params.textures().custom().sample(fixedSun, st).r;
    half rough = half(params.material_constants().roughness_scale());
    if (control.w < 0.0) {
        float r = length(uv-.5);
        float bands = sin(12600.*r)*(1.-smoothstep(.0001,.0006,fwidth(r)));
        rough = half(.265+.06*bands-.04*cos(350.*r));
    }
    half open = half(smoothstep(4.21,4.32,max(p.x,-p.z-2.1)));
    half sky = half(.57+.39*smoothstep(0.,4.2,p.x));
    half3 base = albedo * mix(sky,1.08h,open);
    params.surface().set_base_color(base);
    params.surface().set_emissive_color(albedo * (sun * half3(1.12h,.85h,.54h) + open*.25h));
    params.surface().set_metallic(half(params.material_constants().metallic_scale()));
    params.surface().set_roughness(rough);
    params.surface().set_opacity(half(abs(control.w)));
}
