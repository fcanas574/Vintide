// x64 Unity compatibility for Alloy. Keep the game renderer on D3D12 and
// provide an auxiliary D3D11 device for Unity's startup request. No shared
// resource translation: do not advertise ID3D11On12Device or install globally.
typedef void *Ptr;
typedef unsigned UINT;
typedef int HRESULT;
__declspec(dllimport) Ptr LoadLibraryA(const char *);
__declspec(dllimport) Ptr GetProcAddress(Ptr, const char *);
#define E_FAIL ((HRESULT)0x80004005)
#define E_INVALIDARG ((HRESULT)0x80070057)

static Ptr original(const char *name) {
    static Ptr library;
    if (!library) library = LoadLibraryA("C:\\windows\\system32\\d3d11.dll");
    return library ? GetProcAddress(library, name) : 0;
}

HRESULT D3D11CreateDevice(Ptr a,UINT t,Ptr s,UINT flags,UINT *levels,UINT count,
                          UINT sdk,Ptr *out,UINT *feature,Ptr *ctx) {
    HRESULT (*create)(Ptr,UINT,Ptr,UINT,UINT*,UINT,UINT,Ptr*,UINT*,Ptr*) = original("D3D11CreateDevice");
    if (!create || create == D3D11CreateDevice) return E_FAIL;
    return create(a,t,s,flags,levels,count,sdk,out,feature,ctx);
}
HRESULT D3D11CreateDeviceAndSwapChain(Ptr a,UINT t,Ptr s,UINT flags,UINT *levels,UINT count,
                                     UINT sdk,Ptr desc,Ptr *chain,Ptr *out,UINT *feature,Ptr *ctx) {
    HRESULT (*create)(Ptr,UINT,Ptr,UINT,UINT*,UINT,UINT,Ptr,Ptr*,Ptr*,UINT*,Ptr*) =
        original("D3D11CreateDeviceAndSwapChain");
    if (!create || create == D3D11CreateDeviceAndSwapChain) return E_FAIL;
    return create(a,t,s,flags,levels,count,sdk,desc,chain,out,feature,ctx);
}
HRESULT D3D11CoreCreateDevice(Ptr factory,Ptr adapter,UINT flags,UINT *levels,UINT count,Ptr *out) {
    HRESULT (*create)(Ptr,Ptr,UINT,UINT*,UINT,Ptr*) = original("D3D11CoreCreateDevice");
    if (!create || create == D3D11CoreCreateDevice) return E_FAIL;
    return create(factory,adapter,flags,levels,count,out);
}
HRESULT D3D11On12CreateDevice(Ptr device,UINT flags,UINT *levels,UINT count,
                             Ptr *queues,UINT numQueues,UINT mask,Ptr *out,Ptr *ctx,UINT *feature) {
    if (!device || (numQueues && (!queues || !*queues)) || mask > 1) return E_INVALIDARG;
    HRESULT (*create)(Ptr,UINT,UINT*,UINT,Ptr*,UINT,UINT,Ptr*,Ptr*,UINT*) =
        original("D3D11On12CreateDevice");
    if (!create || create == D3D11On12CreateDevice) return E_FAIL;
    HRESULT hr = create(device,flags,levels,count,queues,numQueues,mask,out,ctx,feature);
    if (hr != (HRESULT)0x80004001) return hr;
    return D3D11CreateDevice(0,1,0,flags,levels,count,7,out,feature,ctx);
}
