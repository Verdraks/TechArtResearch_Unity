Shader "Custom/LitPBR"
{
    Properties
    {
        [Header(Base)]
        [MainColor] _BaseColor("Base Color", Color) = (1, 1, 1, 1)
        [MainTexture] _BaseMap("Base Map", 2D) = "white" {}

        [Header(Material Parameters (Filament 4.8))]
        _Metallic("Metallic", Range(0, 1)) = 0
        _Roughness("Perceptual Roughness", Range(0, 1)) = 0.5
        _Reflectance("Reflectance (dielectric F0)", Range(0, 1)) = 0.5

        [Header(Normal)]
        [Normal][NoScaleOffset] _BumpMap("Normal Map", 2D) = "bump" {}
        _BumpScale("Normal Scale", Float) = 1

        [Header(Specular Distribution)]
        [KeywordEnum(BlinnPhong, GGX, GGX_Anisotropic)] _NDF("Normal Distribution Function", Float) = 1
        _Anisotropy("Anisotropy (GGX Anisotropic only)", Range(-1, 1)) = 0

        // Needed by URP's ShadowCaster / DepthOnly passes (alpha test stays off).
        [HideInInspector] _Cutoff("Alpha Cutoff", Range(0, 1)) = 0.5
    }

    SubShader
    {
        Tags { "RenderType" = "Opaque" "RenderPipeline" = "UniversalPipeline" "Queue" = "Geometry" }

        Pass
        {
            Name "ForwardLit"
            Tags { "LightMode" = "UniversalForward" }

            HLSLPROGRAM
            #pragma target 3.5

            #pragma vertex LitVertex
            #pragma fragment LitFragment

            // --- Material keywords ---
            // KeywordEnum generates: _NDF_BLINNPHONG, _NDF_GGX, _NDF_GGX_ANISOTROPIC
            #pragma shader_feature_local_fragment _NDF_BLINNPHONG _NDF_GGX _NDF_GGX_ANISOTROPIC

            // --- URP keywords (lights & shadows) ---
            #pragma multi_compile _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE _MAIN_LIGHT_SHADOWS_SCREEN
            #pragma multi_compile _ _ADDITIONAL_LIGHTS
            #pragma multi_compile_fragment _ _ADDITIONAL_LIGHT_SHADOWS
            #pragma multi_compile_fragment _ _SHADOWS_SOFT _SHADOWS_SOFT_LOW _SHADOWS_SOFT_MEDIUM _SHADOWS_SOFT_HIGH
            #pragma multi_compile _ _CLUSTER_LIGHT_LOOP

            #pragma multi_compile_instancing

            #include "LitPBRInput.hlsl"
            #include "LitPBRForwardPass.hlsl"
            ENDHLSL
        }

        // Reuse URP's passes so the object casts shadows and writes depth.
        // They only need _BaseMap / _BaseColor / _Cutoff, which LitPBRInput.hlsl declares.
        Pass
        {
            Name "ShadowCaster"
            Tags { "LightMode" = "ShadowCaster" }

            ZWrite On
            ZTest LEqual
            ColorMask 0

            HLSLPROGRAM
            #pragma target 3.5
            #pragma vertex ShadowPassVertex
            #pragma fragment ShadowPassFragment
            #pragma multi_compile_instancing
            #pragma multi_compile_vertex _ _CASTING_PUNCTUAL_LIGHT_SHADOW

            #include "LitPBRInput.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/Shaders/ShadowCasterPass.hlsl"
            ENDHLSL
        }

        Pass
        {
            Name "DepthOnly"
            Tags { "LightMode" = "DepthOnly" }

            ZWrite On
            ColorMask R

            HLSLPROGRAM
            #pragma target 3.5
            #pragma vertex DepthOnlyVertex
            #pragma fragment DepthOnlyFragment
            #pragma multi_compile_instancing

            #include "LitPBRInput.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/Shaders/DepthOnlyPass.hlsl"
            ENDHLSL
        }
    }
}
