Shader "Custom/Photometry"
{
    Properties
    {
        _Albedo("Albedo", Range(0,1)) = 1
        _EV("EV",Float) = 1.0
        _Calibration("Calibration Exposure Scale",Float) = 1.2
        [Toggle] _USELUMEN ("Use Lumen", Integer) = 0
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
            #pragma multi_compile _ _CLUSTER_LIGHT_LOOP
            #pragma shader_feature_local _USELUMEN_ON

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
                float _Albedo;
            float _EV;
                float _Calibration;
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

            //extract intensity light from color, in lm
            float luminance(Light l)
            {
                #if _USELUMEN_ON
                return dot(l.color, float3(0.2126, 0.7152, 0.0722));
                #else
                return max(l.color.x, max(l.color.y, l.color.z));
                #endif
                
            }

            float MyLighting(float3 normalWS, float3 posWS, Light l, int perObjectLightIndex)
            {
                float lm = luminance(l);
                float ndotl = saturate(dot(normalWS, l.direction));
                float E = lm * ndotl * l.distanceAttenuation;
                return E;
            }

            half4 frag(Varyings IN) : SV_Target
            {
                InputData inputData = (InputData)0;
                inputData.positionWS = IN.posWS;
                inputData.normalWS = IN.normalWS;
                inputData.viewDirectionWS = GetWorldSpaceNormalizeViewDir(IN.posWS);
                inputData.normalizedScreenSpaceUV = GetNormalizedScreenSpaceUV(IN.positionHCS);
                
                float E = 0.0;

                // E += MyLighting(IN.normalWS, GetMainLight());
                
                #if defined(_ADDITIONAL_LIGHTS)
                //
                // // Additional light loop for non-main directional lights.
                // #if USE_CLUSTER_LIGHT_LOOP
                // UNITY_LOOP for (uint lightIndex = 0; lightIndex < min(URP_FP_DIRECTIONAL_LIGHTS_COUNT,
                //                            MAX_VISIBLE_LIGHTS); lightIndex++)
                // {
                //     Light additionalLight = GetAdditionalLight(lightIndex, IN.posWS);
                //     lighting += MyLighting(IN.normalWS, additionalLight);
                // }
                // #endif

                // Additional light loop.
                uint pixelLightCount = GetAdditionalLightsCount();
                LIGHT_LOOP_BEGIN(pixelLightCount)
                    int perObjectLightIndex = GetPerObjectLightIndex(lightIndex);
                    Light additionalLight = GetAdditionalLight(lightIndex, IN.posWS);
                    E += MyLighting(SafeNormalize(IN.normalWS),IN.posWS, additionalLight,perObjectLightIndex);
                LIGHT_LOOP_END
                #endif


                float L = E * _Albedo / PI;
                float exposure = 1.0 / (_Calibration * exp2(_EV));
                
                return half4(L.xxx * exposure, 1.0);
            }
            ENDHLSL
        }
    }
}