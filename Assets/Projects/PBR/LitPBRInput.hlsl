#ifndef LIT_PBR_INPUT_INCLUDED
#define LIT_PBR_INPUT_INCLUDED

#include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
// Declares TEXTURE2D(_BaseMap), TEXTURE2D(_BumpMap) + samplers, Alpha(), SampleAlbedoAlpha()
#include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/SurfaceInput.hlsl"

// Every material property must be in this CBUFFER (same layout in every pass) for SRP Batcher compatibility.
// The types must match the property: Color -> half4, _ST -> float4.
CBUFFER_START(UnityPerMaterial)
    float4 _BaseMap_ST;
    half4  _BaseColor;
    half   _Metallic;
    half   _Roughness;
    half   _Reflectance;
    half   _BumpScale;
    half   _Anisotropy;
    half   _Cutoff;
CBUFFER_END

// Raw, artist-facing material values for one pixel (before any remapping).
struct PBRSurface
{
    half3 baseColor;
    half  alpha;
    half  metallic;
    half  perceptualRoughness;
    half  reflectance;
    half  anisotropy;
    half3 normalTS;     // tangent-space normal from the normal map
};

PBRSurface InitializePBRSurface(float2 uv)
{
    PBRSurface s;

    half4 albedo = SampleAlbedoAlpha(uv, TEXTURE2D_ARGS(_BaseMap, sampler_BaseMap)) * _BaseColor;
    s.baseColor = albedo.rgb;
    s.alpha     = albedo.a;

    s.metallic            = _Metallic;
    s.perceptualRoughness = _Roughness;
    s.reflectance         = _Reflectance;
    s.anisotropy          = _Anisotropy;

    half4 packedNormal = SAMPLE_TEXTURE2D(_BumpMap, sampler_BumpMap, uv);
    s.normalTS = UnpackNormalScale(packedNormal, _BumpScale);

    return s;
}

#endif // LIT_PBR_INPUT_INCLUDED
