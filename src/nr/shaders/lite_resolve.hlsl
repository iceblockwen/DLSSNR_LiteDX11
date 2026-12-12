// SPDX-License-Identifier: GPL-3.0-or-later
// The NR answer in the game's own signal: proxy decode, white-point restore, the
// OkLab compose that keeps the original highlights, gain, contrast-adaptive
// sharpening and alpha. Former lite_color mode 1.
cbuffer Params:register(b0) {
 uint w,h,display;float white,preMul;uint liveExposure;
 float differenceGain;uint composed;float exponent,trim;uint reserved;
 float sharpness;
};
Texture2D<float4> source:register(t0),model:register(t1),original:register(t2),exposure:register(t3);
RWTexture2D<float4> target:register(u0);
#include "lite_common.hlsli"
[numthreads(8,8,1)]void Main(uint3 id:SV_DispatchThreadID){
 if(id.x>=w||id.y>=h)return;
 float4 base=original.Load(int3(id.xy,0));
 base.rgb=max(base.rgb,0);
 float3 proxy=source.Load(int3(id.xy,0)).rgb;
 float3 raw=model.Load(int3(id.xy,0)).rgb;
 // Sharpen the model output before decoding or composing so all five taps share a color domain.
 [branch] if(sharpness>0)
 {
  uint2 p=max(id.xy,1u)-1u;
  uint2 q=min(id.xy+1u,uint2(w-1,h-1));
  float3 nb=model.Load(int3(p.x,id.y,0)).rgb,nd=model.Load(int3(id.x,p.y,0)).rgb;
  float3 nf=model.Load(int3(q.x,id.y,0)).rgb,nh=model.Load(int3(id.x,q.y,0)).rgb;
  float3 e=max(raw,0);
  // Only scale HDR rings down; never lift a dark or LDR one up.
  float3 peak=max(max(e,max(nb,nd)),max(nf,nh));
  float localScale=max(1.0,max(peak.r,max(peak.g,peak.b)));
  float3 en=e/localScale,bn=max(nb/localScale,0),dn=max(nd/localScale,0);
  float3 fn=max(nf/localScale,0),hn=max(nh/localScale,0);
  float3 minRGB=min(min(bn,dn),min(fn,hn)),maxRGB=max(max(bn,dn),max(fn,hn));
  // Clamp denominators away from zero for black and white neighbourhoods.
  float3 hitMin=minRGB/max(4.0*maxRGB,1e-5);
  float3 hitMax=(1.0-maxRGB)/min(4.0*minRGB-4.0,-1e-5);
  float3 lobeRGB=max(-hitMin,hitMax);
  float lobe=max(-0.1875,min(max(lobeRGB.r,max(lobeRGB.g,lobeRGB.b)),0.0))*sharpness;
  // Add the RCAS high-pass term so a flat field keeps its original value.
  raw+=(bn+dn+fn+hn-4.0*en)*(lobe*localScale/(4.0*lobe+1.0));
 }
 if(!display){proxy=SrgbToLinear(proxy);raw=SrgbToLinear(raw);}

 float3 answer=display?raw:Decode(raw);
 float norm=display?1:White();float originalLuma=dot(base.rgb,float3(.2126,.7152,.0722))/norm;
 float modelLuma=dot(answer,float3(.2126,.7152,.0722));float3 result=base.rgb/norm;
 if(composed)result=Compose(result,proxy,raw);
 else if(modelLuma>1e-5)result=answer*(clamp(modelLuma,originalLuma/MaxLuminanceRatio,originalLuma*MaxLuminanceRatio)/modelLuma);
 result*=norm;
 result=ApplyGain(base.rgb,result);
 target[id.xy]=float4(result,base.a);
}
