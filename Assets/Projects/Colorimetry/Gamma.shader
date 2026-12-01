Shader "Custom/Gamma"
{
    Properties
    {
        [MainColor] _BaseColor("Base Color", Color) = (1, 1, 1, 1)
        [MainTexure] _BaseMap("Bae Map", 2D) = "white" {}
        [KeywordEnum(None, SRGB, Linear)] _Gamma ("Use Gamma", Float) = 0
        _Steps ("Steps", Int) = 8
    }

    SubShader
    {
        Tags
        {
            "RenderType" = "Opaque" "RenderPipeline" = "UniversalPipeline"
        }

        Pass
        {
            HLSLPROGRAM
            #pragma vertex vert
            #pragma fragment frag

            #pragma  shader_feature_local _GAMMA_NONE _GAMMA_LINEAR _GAMMA_SRGB 

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            // #include  "Packages/com.unity.render-pipelines.core/ShaderLibrary/Color.hlsl"

            struct Attributes
            {
                float4 positionOS : POSITION;
                float2 uv : TEXCOORD0;
            };

            struct Varyings
            {
                float4 positionHCS : SV_POSITION;
                float2 uv : TEXCOORD0;
            };


            TEXTURE2D(_BaseMap);
            SAMPLER(sampler_BaseMap);
            
            CBUFFER_START(UnityPerMaterial)
                half4 _BaseColor;
                int _Steps;
            CBUFFER_END

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                OUT.positionHCS = TransformObjectToHClip(IN.positionOS.xyz);
                OUT.uv = IN.uv;
                return OUT;
            }

            half LinearToSRGB(half c)
            {
                 if (c >= 0.0031308)
                {
                    return  c * 12.92;
                }
                return 1.055 * pow(c , 1/2.4) - 0.055;
            }

            half4 LinearToSRGB(half4 c)
            {
                return half4 (LinearToSRGB(c.x), LinearToSRGB(c.y), LinearToSRGB(c.z),1.0);
            }

            half SRGBToLinear(half c)
            {
                if (c <= 0.04045)
                {
                    return  c / 12.92;
                }
                return pow(((c+ 0.055) /1.055), 2.4);
            }

            half4 SRGBToLinear(half4 c)
            {
                return  half4(SRGBToLinear(c.x), SRGBToLinear(c.y), SRGBToLinear(c.z),1.0);
            }
            
            half4 frag(Varyings IN) : SV_Target
            {
                
                // IN.uv *= _Steps;
                // half c = floor(IN.uv.x) / _Steps;
                half4 color = SAMPLE_TEXTURE2D(_BaseMap,sampler_BaseMap,IN.uv);
                
                #if _GAMMA_G20
                color = LinearToGamma20(color);
                #elif _GAMMA_G22
                color = LinearToGamma22(color);
                #elif _GAMMA_SRGB
                color = LinearToSRGB(color);
                #elif  _GAMMA_LINEAR
                color = SRGBToLinear(color);
                #endif
                
                return color;
            }
            ENDHLSL
        }
    }
}