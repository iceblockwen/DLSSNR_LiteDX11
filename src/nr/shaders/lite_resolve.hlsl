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
// A neighbourhood texel in the domain `result` ends up in, reached the same way the
// current texel was: linearised, then decoded when the frame is scene-linear.
float3 Neighbour(float3 v){return display?SrgbToLinear(v):Decode(SrgbToLinear(v));}
[numthreads(8,8,1)]void Main(uint3 id:SV_DispatchThreadID){
 if(id.x>=w||id.y>=h)return;
 float4 base=original.Load(int3(id.xy,0));
 base.rgb=max(base.rgb,0);
 float3 proxy=source.Load(int3(id.xy,0)).rgb;
 float3 modelRaw=model.Load(int3(id.xy,0)).rgb;float3 raw=modelRaw;
 if(!display){proxy=SrgbToLinear(proxy);raw=SrgbToLinear(raw);}

 float3 answer=display?raw:Decode(raw);
 float norm=display?1:White();float originalLuma=dot(base.rgb,float3(.2126,.7152,.0722))/norm;
 float modelLuma=dot(answer,float3(.2126,.7152,.0722));float3 result=base.rgb/norm;
 if(composed)result=Compose(result,proxy,raw);
 else if(modelLuma>1e-5)result=answer*(clamp(modelLuma,originalLuma/MaxLuminanceRatio,originalLuma*MaxLuminanceRatio)/modelLuma);
 result*=norm;
#ifdef LITE_SHARPEN
 // Contrast-adaptive sharpening after the compose, which is the last step that rewrites
 // the local luma, and before ApplyGain so DifferenceGain scales the sharpening with the
 // rest of the difference. The limiter is FidelityFX RCAS: the lobe it derives follows the
 // texel's own ring, so flat and blown-out areas are left alone and only real contrast
 // gains slope. It is not a halo-free filter - at 1.0 the lobe is at its -0.1875 bound,
 // which is a 4x gain on the high-pass, so the amount is meant to be tuned, not maxed.
 // The ring must be sampled from `model`, never from `original` or `target`: with a
 // bridge-provided colour output those are the textures being written.
 //
 // Compiled twice rather than branched at runtime. FXC predicates this block flat for the
 // whole dispatch even under [branch] once it is this large, which would charge every
 // frame for four taps at sharpness 0. The plain build has no block at all.
 {
  uint2 p=max(id.xy-1u,0u),q=min(id.xy+1u,uint2(w-1,h-1));
  float3 nb=Neighbour(model.Load(int3(p.x,id.y,0)).rgb),nd=Neighbour(model.Load(int3(id.x,p.y,0)).rgb);
  float3 nf=Neighbour(model.Load(int3(q.x,id.y,0)).rgb),nh=Neighbour(model.Load(int3(id.x,q.y,0)).rgb);
  float3 e=max(result,0);
  // Only scale HDR rings down; never lift a dark or LDR one up.
  float localScale=max(max(e.r,max(e.g,e.b)),max(max(nb.r,max(nb.g,nb.b)),max(max(nd.r,max(nd.g,nd.b)),max(max(nf.r,max(nf.g,nf.b)),max(nh.r,max(nh.g,nh.b))))));
  localScale=max(localScale,1.0);
  float3 en=max(e/localScale,0),bn=max(nb/localScale,0),dn=max(nd/localScale,0);
  float3 fn=max(nf/localScale,0),hn=max(nh/localScale,0);
  float3 minRGB=min(min(bn,dn),min(fn,hn)),maxRGB=max(max(bn,dn),max(fn,hn));
  // Numerically stable RCAS limiters; the peaks are the ring's own extremes. The second
  // denominator is `min`, not the `max` the reference writes: 4*minRGB-4 is zero when the
  // ring is pure white, and max(0, -1e-5) keeps that zero, so 0/0 turned the texel into a
  // NaN on any flat highlight. min() holds the denominator at -1e-5 instead, which leaves
  // the lobe at 0 there - a blown-out area is not sharpened - and leaves every other case
  // identical, because -hitMin wins the max below either way.
  float3 hitMin=minRGB/max(4.0*maxRGB,1e-5);
  float3 hitMax=(1.0-maxRGB)/min(4.0*minRGB-4.0,-1e-5);
  float3 lobeRGB=max(-hitMin,hitMax);
  float lobe=max(-0.1875,min(max(lobeRGB.r,max(lobeRGB.g,lobeRGB.b)),0.0))*sharpness;
  result=((bn+dn+fn+hn)*lobe+en)*rcp(4.0*lobe+1.0)*localScale;
 }
#endif
 result=ApplyGain(base.rgb,result);
 target[id.xy]=float4(max(result,0),base.a);
}
