Shader "Custom/Radiometry"
{
    Properties
    {
        _Intensity("Intensity", Float) = 10
    }

    SubShader
    {
        Tags
        {
            "RenderType" = "Opaque" "RenderPipeline" = "UniversalPipeline" "Queue" = "Geometry"
        }

        Pass
        {
            HLSLPROGRAM
            #pragma vertex vert
            #pragma fragment frag

            #pragma multi_compile _ _ADDITIONAL_LIGHTS

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"

            struct Attributes
            {
                float4 positionOS : POSITION;
                float4 normalOS : NORMAL;
            };

            struct Varyings
            {
                float4 positionHCS : SV_POSITION;
                float3 posWS : TEXCOORD2;
                float3 normalWS : TEXCOORD3;
            };


            CBUFFER_START(UnityPerMaterial)
                float _Intensity;
            CBUFFER_END

            Varyings vert(Attributes IN)
            {
                Varyings OUT;
                OUT.normalWS = TransformObjectToWorldNormal(IN.normalOS.xyz);
                float3 posWS = TransformObjectToWorld(IN.positionOS.xyz);
                OUT.positionHCS = TransformWorldToHClip(posWS);
                OUT.posWS = posWS;
                return OUT;
            }

            half4 frag(Varyings IN) : SV_Target
            {
                uint lCount = GetAdditionalLightsCount();
                LIGHT_LOOP_BEGIN(lCount)
                    Light l = GetAdditionalLight(lightIndex, IN.posWS);
                    int perObjectLightIndex = GetPerObjectLightIndex(lightIndex);

                    float3 lPosWS = _AdditionalLightsPosition[perObjectLightIndex];
                    float dSquare = pow(lPosWS.x - IN.posWS.x, 2) + pow(lPosWS.y - IN.posWS.y, 2) + pow(
                        lPosWS.z - IN.posWS.z, 2);
                    float ndotl = saturate(dot(IN.normalWS, l.direction));
                    float E = _Intensity * ndotl / dSquare;

                    float L = E / PI;
                
                    return half4(L.xxx, 1);
                LIGHT_LOOP_END
                return 0;
            }
            ENDHLSL
        }
    }
}