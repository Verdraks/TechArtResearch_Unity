#ifndef LIT_PBR_FORWARD_PASS_INCLUDED
#define LIT_PBR_FORWARD_PASS_INCLUDED

// RealtimeLights gives GetMainLight / GetAdditionalLight / shadows / Forward+ cluster loop.
// We deliberately do NOT include URP's Lighting.hlsl: it pulls BRDF.hlsl + core BSDF.hlsl, which already
// define D_GGX, F_Schlick, ... and would clash with (or hide) the functions you write below.
#include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/RealtimeLights.hlsl"
#include "Packages/com.unity.render-pipelines.core/ShaderLibrary/SphericalHarmonics.hlsl"
// DecodeHDREnvironment(). Safe to include: unlike ImageBasedLighting.hlsl it does not pull BSDF.hlsl (no D_GGX clash).
#include "Packages/com.unity.render-pipelines.core/ShaderLibrary/EntityLighting.hlsl"

// ============================================================================
// Vertex I/O
// ============================================================================

struct Attributes
{
    float4 positionOS : POSITION;
    float3 normalOS   : NORMAL;
    float4 tangentOS  : TANGENT;    // w = bitangent sign, needed for normal map + anisotropy
    float2 uv         : TEXCOORD0;
    UNITY_VERTEX_INPUT_INSTANCE_ID
};

struct Varyings
{
    float4 positionCS  : SV_POSITION;
    float2 uv          : TEXCOORD0;
    float3 positionWS  : TEXCOORD1;
    float3 normalWS    : TEXCOORD2;
    float4 tangentWS   : TEXCOORD3;  // xyz = tangent, w = sign
    UNITY_VERTEX_INPUT_INSTANCE_ID
};

// ============================================================================
// Data used by the BRDF
// ============================================================================

// Material values AFTER remapping (Filament 4.8 "Parameterization").
struct MaterialData
{
    real3 diffuseColor;     // albedo that goes into the diffuse lobe
    real3 f0;               // specular reflectance at normal incidence
    real  perceptualRoughness;
    real  roughness;        // "alpha" used in the D and V terms
    real  roughnessT;       // anisotropic alpha along the tangent   (alpha_x)
    real  roughnessB;       // anisotropic alpha along the bitangent (alpha_y)

    real3 N;                // shading normal (WS)
    real3 T;                // shading tangent (WS)
    real3 B;                // shading bitangent (WS)
};

// All the dot products of one light / view configuration. Compute once, reuse in D, V, F.
struct LightContext
{
    real3 L;
    real3 V;
    real3 H;
    real  NoL;
    real  NoV;
    real  NoH;
    real  LoH;
    real  ToH;              // for anisotropy
    real  BoH;              // for anisotropy
};

// ============================================================================
// TODO: Parameter remapping  (Filament 4.8 / RTR4 9.5 Fresnel & 9.8 BRDF models)
// ============================================================================

// Perceptual roughness (slider, linear for the artist) -> alpha used by the NDF.
real RemapPerceptualRoughness(real perceptualRoughness)
{
    // TODO: Filament 4.8.3.3 "Roughness remapping and clamping".
    //       Think about what happens to the highlight when alpha reaches exactly 0.

    perceptualRoughness =  max (perceptualRoughness, 0.089);
    real a = perceptualRoughness * perceptualRoughness;
    return a;
}

// Dielectric F0 from the "reflectance" slider, metals use their base color.
real3 ComputeF0(real3 baseColor, real metallic, real reflectance)
{
    // TODO: Filament 4.8.3.2 "Reflectance" (what F0 does 0.5 map to? why?)
    //       then blend dielectric / metal with metallic.
    real3 f0 = reflectance * reflectance * 0.16 * (1.0-metallic) + metallic * baseColor;
    return f0;
}

// Metals have no diffuse lobe.
real3 ComputeDiffuseAlbedo(real3 baseColor, real metallic)
{
    // TODO: Filament 4.8.3.1 "Base color"
    return baseColor * (1.0 - metallic);
}

// Splits alpha into alpha_T / alpha_B from the anisotropy parameter [-1, 1].
void ComputeAnisotropicRoughness(real roughness, real anisotropy, out real roughnessT, out real roughnessB)
{
    // TODO: Filament 4.12.2 "Anisotropic specular BRDF" (Kulla & Conty mapping),
    //       or RTR4 9.8.1 (Burley's mapping with an aspect ratio). Compare both!
    
    roughnessT = max(roughness * (1.0 + anisotropy),0.001);
    roughnessB = max(roughness * (1.0 - anisotropy),0.001); 
}

// ============================================================================
// TODO: D - Normal Distribution Functions   (RTR4 9.8 / Filament 4.4.1 & 4.12.2)
// Each returns a density, NOT a value in [0,1]. It can be > 1 for smooth surfaces.
// ============================================================================

real D_BlinnPhong(real NoH, real roughness)
{
    // TODO: RTR4 9.8.1 "Isotropic NDFs": Blinn-Phong NDF.
    //       It uses an exponent, not alpha: find the alpha <-> exponent conversion
    //       so the three NDFs are comparable with the same slider.
    //       Don't forget the normalization factor (so energy is conserved).

    real a = 2*( 1/(roughness*roughness) - 1.0);
    real d = INV_PI * (a * 0.5 +1.0) * pow(NoH, a);
    
    return d;
}

real D_GGX(real NoH, real roughness)
{
    // TODO: RTR4 9.8.1 GGX / Trowbridge-Reitz, Filament 4.4.1.

    real a = NoH * roughness;

    real k = roughness / (1.0- NoH * NoH + a * a);
    real d = k*k*INV_PI;
        
    return d;
}

real D_GGX_Anisotropic(real NoH, real ToH, real BoH, real roughnessT, real roughnessB)
{
    // TODO: RTR4 9.8.1 "Anisotropic NDFs", Filament 4.12.2.
    //       Sanity check: with roughnessT == roughnessB it must equal D_GGX.

    real a2 = roughnessT * roughnessB;

    real3 v = real3(ToH * roughnessB, roughnessT * BoH, NoH * a2);
    real v2 = dot(v,v);

    real w2 = a2 / v2;
    
    return a2 * w2 * w2 * INV_PI;
}

// Keyword dispatch: chosen with the "Normal Distribution Function" enum on the material.
real NormalDistributionFunction(MaterialData m, LightContext c)
{
#if defined(_NDF_BLINNPHONG)
    return D_BlinnPhong(c.NoH, m.roughness);
#elif defined(_NDF_GGX_ANISOTROPIC)
    return D_GGX_Anisotropic(c.NoH, c.ToH, c.BoH, m.roughnessT, m.roughnessB);
#else // _NDF_GGX
    return D_GGX(c.NoH, m.roughness);
#endif
}

// ============================================================================
// TODO: G / V - Geometric occlusion (masking-shadowing)   (RTR4 9.7 / Filament 4.4.2)
// ============================================================================

// Filament folds the 1 / (4 NoL NoV) denominator of Cook-Torrance into this term
// and calls it the "visibility" V. RTR4 writes the same idea as G2 / (4 |n.l| |n.v|).
// Decide which convention you use and be consistent in CookTorranceSpecular().
real GeometricOcclusion(real NoV, real NoL, real roughness)
{
    // TODO: height-correlated Smith G2 for GGX (RTR4 9.7, Filament 4.4.2).
    //       Bonus: compare with the separable / Schlick approximation.
    
    real a = roughness;
    real GGXV = NoL * (NoV * (1.0 - a) + a);
    real GGXL = NoV * (NoL * (1.0 - a) + a);
    return 0.5 / (GGXV + GGXL);
}

// ============================================================================
// TODO: F - Fresnel   (RTR4 9.5 / Filament 4.4.3)
// ============================================================================

real3 SchlickFresnel(real3 f0, real LoH)
{
    real f = pow(1.0-LoH,5.0);
    return f + f0 * (1-f);
}

// ============================================================================
// TODO: Lobes
// ============================================================================

// Specular lobe: microfacet Cook-Torrance  (RTR4 9.8 eq. "specular microfacet BRDF", Filament 4.4)
real3 CookTorranceSpecular(MaterialData m, LightContext c)
{
    real  D = NormalDistributionFunction(m, c);
    real  V = GeometricOcclusion(c.NoV, c.NoL, m.roughness);
    real3 F = SchlickFresnel(m.f0, c.LoH);
    
    // TODO: combine D, G (or V) and F.
    return (D * V * F);
}

// Diffuse lobe  (RTR4 9.9, Filament 4.5)
real3 LambertDiffuse(MaterialData m)
{
    // TODO: Lambert. Where does the 1/PI come from? (hint: integrate over the hemisphere)
    //       Bonus: Filament also gives Disney / Burley diffuse.
    return m.diffuseColor * INV_PI;
}

// ============================================================================
// Specular IBL - split sum approximation   (Karis 2013, Filament 5.3.4, RTR4 10.5.2)
//
//   specularIBL = prefiltered(R, roughness) * (F0 * A + B)
//                 ------------------------   -------------
//                 what the environment sends  how much the material reflects (DFG / "env BRDF")
// ============================================================================

// Number of roughness mips Unity bakes in a reflection probe (same default as core ImageBasedLighting.hlsl).
#ifndef UNITY_SPECCUBE_LOD_STEPS
    #define UNITY_SPECCUBE_LOD_STEPS 6
#endif

// Perceptual roughness -> cubemap mip. Must match how Unity convolved the mips, hence the same
// non-linear curve as core's PerceptualRoughnessToMipmapLevel(): the GGX lobe footprint grows faster
// than linearly at low roughness, so a linear mapping would make smooth materials too blurry.
real ReflectionMipFromPerceptualRoughness(real perceptualRoughness)
{
    real curved = perceptualRoughness * (1.7 - 0.7 * perceptualRoughness);
    return curved * UNITY_SPECCUBE_LOD_STEPS;
}

// Factor 1: radiance of the environment, pre-blurred by the GGX lobe and stored in mips.
// _GlossyEnvironmentCubeMap = the sky reflection URP binds globally (Lighting window > Environment Reflections).
// It does NOT include scene reflection probes: those need URP's GlossyEnvironmentReflection() (probe atlas in Forward+).
real3 SamplePrefilteredEnvironment(real3 R, real perceptualRoughness)
{
    real mip = ReflectionMipFromPerceptualRoughness(perceptualRoughness);
    // _LOD: WE pick the mip from roughness. Plain SAMPLE_TEXTURECUBE would let the GPU pick it from screen derivatives.
    real4 encoded = SAMPLE_TEXTURECUBE_LOD(_GlossyEnvironmentCubeMap, sampler_GlossyEnvironmentCubeMap, R, mip);
    // The probe can be stored in an encoded HDR format (RGBM, ...) depending on the platform.
    return DecodeHDREnvironment(encoded, _GlossyEnvironmentCubeMap_HDR);
}

// Factor 2: integral of the specular BRDF * cos over the hemisphere for a WHITE environment.
// Schlick is linear in F0, so the integral splits into F0 * A + B, with A, B depending only on (NoV, roughness).
// This is Karis' analytic fit of the DFG LUT ("Physically Based Shading on Mobile", 2014).
// Its "Roughness" is the perceptual one (Unreal's slider).
real3 EnvironmentBRDFApprox(real3 f0, real perceptualRoughness, real NoV)
{
    const real4 c0 = real4(-1.0, -0.0275, -0.572,  0.022);
    const real4 c1 = real4( 1.0,  0.0425,  1.04,  -0.04);
    real4 r = perceptualRoughness * c0 + c1;
    // exp2(-9.28 * NoV) is the Fresnel-like falloff: it rises fast when NoV -> 0 (grazing angles).
    real  a004 = min(r.x * r.x, exp2(-9.28 * NoV)) * r.x + r.y;
    real2 AB   = real2(-1.04, 1.04) * a004 + r.zw;
    // AB.x = A (scales F0), AB.y = B (added regardless of F0 -> the Fresnel rim on dielectrics).
    return f0 * AB.x + AB.y;
}

real3 EvaluateSpecularIBL(MaterialData m, real3 V)
{
    // Mirror direction of the view: center of the specular lobe.
    // reflect() expects the INCOMING vector, V leaves the surface -> -V.
    real3 R   = reflect(-V, m.N);
    real  NoV = max(dot(m.N, V), 1e-4);

    real3 prefiltered = SamplePrefilteredEnvironment(R, m.perceptualRoughness);
    real3 envBRDF     = EnvironmentBRDFApprox(m.f0, m.perceptualRoughness, NoV);
    return prefiltered * envBRDF;
}

// ============================================================================
// Lighting model
// ============================================================================

LightContext ComputeLightContext(MaterialData m, real3 L, real3 V)
{
    LightContext c;
    c.L = L;
    c.V = V;
    c.H = SafeNormalize(L + V);

    // Clamp to avoid negatives and divisions by 0 in the BRDF terms.
    c.NoL = saturate(dot(m.N, L));
    c.NoV = max(dot(m.N, V), 1e-4);
    c.NoH = saturate(dot(m.N, c.H));
    c.LoH = saturate(dot(L, c.H));
    c.ToH = dot(m.T, c.H);
    c.BoH = dot(m.B, c.H);
    return c;
}

// Outgoing radiance for ONE light:  Lo = f(l, v) * E_L * (n.l)   (RTR4 9.4, Filament 4.6 "Standard model")
real3 EvaluateLight(MaterialData m, Light light, real3 V)
{
    LightContext c = ComputeLightContext(m, light.direction, V);

    // TODO: build the full BRDF f = diffuse + specular, then multiply by the light
    //       (light.color, light.distanceAttenuation, light.shadowAttenuation) and NoL.
    //       Question for yourself: why does energy conservation matter between the two lobes?
    real3 brdf = LambertDiffuse(m) + CookTorranceSpecular(m, c);
    
    return brdf * c.NoL * light.color * (light.distanceAttenuation * light.shadowAttenuation);
}

// Light loop. This part is URP plumbing, not theory: main light + additional lights (Forward and Forward+).
real3 PhysicallyBasedLighting(MaterialData m, float3 positionWS, float2 normalizedScreenSpaceUV)
{
    real3 V = GetWorldSpaceNormalizeViewDir(positionWS);

    // --- Main directional light (with shadows)
    float4 shadowCoord = TransformWorldToShadowCoord(positionWS);
    Light mainLight = GetMainLight(shadowCoord);
    real3 color = EvaluateLight(m, mainLight, V);

    // --- Additional lights
#if defined(_ADDITIONAL_LIGHTS)
    // LIGHT_LOOP_BEGIN reads a variable literally named "inputData" in Forward+.
    InputData inputData = (InputData)0;
    inputData.positionWS = positionWS;
    inputData.normalizedScreenSpaceUV = normalizedScreenSpaceUV;

    #if USE_CLUSTER_LIGHT_LOOP
    // In Forward+, additional *directional* lights are not in the clusters: loop them first.
    [loop] for (uint dirIndex = 0; dirIndex < min(URP_FP_DIRECTIONAL_LIGHTS_COUNT, MAX_VISIBLE_LIGHTS); dirIndex++)
    {
        Light dirLight = GetAdditionalLight(dirIndex, positionWS, half4(1, 1, 1, 1));
        color += EvaluateLight(m, dirLight, V);
    }
    #endif

    uint pixelLightCount = GetAdditionalLightsCount();
    LIGHT_LOOP_BEGIN(pixelLightCount)
        Light light = GetAdditionalLight(lightIndex, positionWS, half4(1, 1, 1, 1));
        color += EvaluateLight(m, light, V);
    LIGHT_LOOP_END
#endif

    // --- Indirect diffuse: L2 spherical harmonics from the Lighting window (Lambert is a blur -> 9 coeffs are enough).
    float4 sh[7] = { unity_SHAr, unity_SHAg, unity_SHAb, unity_SHBr, unity_SHBg, unity_SHBb, unity_SHC };
    color += max(0, SampleSH9(sh, (float3)m.N)) * m.diffuseColor;

    // --- Indirect specular: environment reflection (split sum).
    color += EvaluateSpecularIBL(m, V);

    return color;
}

// ============================================================================
// Entry points
// ============================================================================

Varyings LitVertex(Attributes IN)
{
    Varyings OUT = (Varyings)0;
    UNITY_SETUP_INSTANCE_ID(IN);
    UNITY_TRANSFER_INSTANCE_ID(IN, OUT);

    VertexPositionInputs pos = GetVertexPositionInputs(IN.positionOS.xyz);
    VertexNormalInputs   nrm = GetVertexNormalInputs(IN.normalOS, IN.tangentOS);

    OUT.positionCS = pos.positionCS;
    OUT.positionWS = pos.positionWS;
    OUT.normalWS   = nrm.normalWS;
    OUT.tangentWS  = float4(nrm.tangentWS, IN.tangentOS.w * GetOddNegativeScale());
    OUT.uv         = TRANSFORM_TEX(IN.uv, _BaseMap);
    return OUT;
}

MaterialData InitializeMaterialData(PBRSurface s, Varyings IN)
{
    MaterialData m;

    // TBN: tangent space -> world space
    real3 n = normalize(IN.normalWS);
    real3 t = normalize(IN.tangentWS.xyz);
    real3 b = cross(n, t) * IN.tangentWS.w;
    real3x3 TBN = real3x3(t, b, n);

    m.N = normalize(mul(s.normalTS, TBN));
    // Re-orthogonalize T against the mapped normal (Gram-Schmidt) so anisotropy follows the normal map.
    m.T = normalize(t - m.N * dot(t, m.N));
    m.B = cross(m.N, m.T) * IN.tangentWS.w;

    m.perceptualRoughness = s.perceptualRoughness;
    m.roughness           = RemapPerceptualRoughness(s.perceptualRoughness);
    ComputeAnisotropicRoughness(m.roughness, s.anisotropy, m.roughnessT, m.roughnessB);

    m.diffuseColor = ComputeDiffuseAlbedo(s.baseColor, s.metallic);
    m.f0           = ComputeF0(s.baseColor, s.metallic, s.reflectance);
    return m;
}

half4 LitFragment(Varyings IN) : SV_Target
{
    UNITY_SETUP_INSTANCE_ID(IN);

    PBRSurface   surface  = InitializePBRSurface(IN.uv);
    MaterialData material = InitializeMaterialData(surface, IN);

    float2 screenUV = GetNormalizedScreenSpaceUV(IN.positionCS);
    real3 color = PhysicallyBasedLighting(material, IN.positionWS, screenUV);

    return half4(color, 1);
}

#endif // LIT_PBR_FORWARD_PASS_INCLUDED
