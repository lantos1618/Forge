// GPUAdapterInfo has no backend field. Select it explicitly in Dawn so the
// profile records the API used by this worker, even on multi-API systems.
export const dawnBackend=process.platform==="win32" ? "d3d12" : process.platform==="darwin" ? "metal" : "vulkan"

type AdapterInfo=Pick<GPUAdapterInfo,"vendor"|"architecture"|"device"|"description"|"isFallbackAdapter">
export type WebGPUAdapter=Readonly<AdapterInfo & {backend:typeof dawnBackend}>

// A software Vulkan ICD can be the default adapter even without a fallback
// request. Check all available identity fields, including the driver string.
const software=/swiftshader|llvmpipe|lavapipe|softpipe|swrast|software (render|raster|adapter)|basic render driver|\b(warp|cpu|lvp)\b/i
export function hardwareAdapter(info:AdapterInfo):WebGPUAdapter {
  const {vendor,architecture,device,description,isFallbackAdapter}=info
  const label=[vendor,architecture,device,description].join(" ").trim()
  if (!label || isFallbackAdapter!==false || software.test(label.replace(/[_-]/g," ")) ||
      (/^microsoft$/i.test(vendor) && /^0x0*8c$/i.test(device)))
    throw new Error("Cannot run the V8 hardware solver on a fallback or software adapter. "+label)
  return {backend:dawnBackend,vendor,architecture,device,description,isFallbackAdapter}
}
