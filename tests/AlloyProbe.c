// Freestanding x64 Windows smoke test. COM slots follow d3d11.h and d3d12.h.
// No Windows SDK, game, user account or visible window is required.
typedef unsigned int UINT;
typedef unsigned long long UINT64;
typedef int HRESULT;
typedef void *Ptr;
__declspec(dllimport) Ptr LoadLibraryA(char *);
__declspec(dllimport) Ptr GetProcAddress(Ptr, char *);
__declspec(dllimport) Ptr GetStdHandle(UINT);
__declspec(dllimport) int WriteFile(Ptr, char *, UINT, UINT *, Ptr);
__declspec(dllimport) void ExitProcess(UINT);
__declspec(dllimport) void Sleep(UINT);

static void report(char *label, UINT value) {
    char hex[10];
    UINT len = 0, written;
    while (label[len]) ++len;
    WriteFile(GetStdHandle(-11), label, len, &written, 0);
    for (UINT i = 0; i < 8; i++) hex[i] = "0123456789abcdef"[value >> ((7-i)*4) & 15];
    hex[8] = 13;
    hex[9] = 10;
    WriteFile(GetStdHandle(-11), hex, 10, &written, 0);
}

#define METHOD(obj, slot, ret, ...) ((ret (*)(Ptr, __VA_ARGS__))(*(Ptr **)(obj))[slot])
#define CHECK(expr) do { HRESULT hr = (expr); if (hr < 0) { report(#expr " failed ", hr); return 1; } } while (0)

static int render11(void) {
    Ptr device = 0, ctx = 0, target = 0, staging = 0, view = 0;
    UINT level = 0;
    HRESULT (*create)(Ptr,UINT,Ptr,UINT,Ptr,UINT,UINT,Ptr*,UINT*,Ptr*) =
        GetProcAddress(LoadLibraryA("d3d11.dll"), "D3D11CreateDevice");
    if (!create) return 1;
    CHECK(create(0, 1, 0, 0, 0, 0, 7, &device, &level, &ctx));
    report("DX11 feature level ", level);
    // 4x4 RGBA8 render target, followed by a CPU-readable staging copy.
    UINT desc[] = {4,4,1,1,28,1,0,0,32,0,0};
    CHECK(METHOD(device,5,HRESULT,Ptr,Ptr,Ptr*)(device,desc,0,&target));
    CHECK(METHOD(device,9,HRESULT,Ptr,Ptr,Ptr*)(device,target,0,&view));
    desc[7] = 3; desc[8] = 0; desc[9] = 0x20000;
    CHECK(METHOD(device,5,HRESULT,Ptr,Ptr,Ptr*)(device,desc,0,&staging));
    float magenta[] = {1,0,1,1};
    METHOD(ctx,50,void,Ptr,Ptr)(ctx,view,magenta);
    METHOD(ctx,47,void,Ptr,Ptr)(ctx,staging,target);
    struct { UINT *data; UINT rowPitch, depthPitch; } mapped;
    CHECK(METHOD(ctx,14,HRESULT,Ptr,UINT,UINT,UINT,Ptr)(ctx,staging,0,1,0,&mapped));
    UINT pixel = mapped.data[0];
    METHOD(ctx,15,void,Ptr,UINT)(ctx,staging,0);
    report("DX11 pixel ", pixel);
    return pixel != 0xffff00ff || level < 0xb000;
}

static int signal12(void) {
    UINT deviceID[] = {0x189819f1,0x4b571db6,0x211854be,0xf7859b33};
    UINT queueID[] = {0x0ec870a6,0x4c225d7e,0xaa5bfc8c,0xed1676e0};
    UINT fenceID[] = {0x0a753dcf,0x4b91c4d8,0x5abef6ad,0x765ad960};
    HRESULT (*create)(Ptr,UINT,Ptr,Ptr*) =
        GetProcAddress(LoadLibraryA("d3d12.dll"), "D3D12CreateDevice");
    if (!create) return 1;
    Ptr device = 0, queue = 0, fence = 0;
    CHECK(create(0,0xb000,deviceID,&device));
    UINT desc[] = {0,0,0,0};
    CHECK(METHOD(device,8,HRESULT,Ptr,Ptr,Ptr*)(device,desc,queueID,&queue));
#ifdef MEGABONK
    Ptr aux = 0, context = 0; UINT level=0;
    HRESULT (*on12)(Ptr,UINT,Ptr,UINT,Ptr*,UINT,UINT,Ptr*,Ptr*,UINT*) =
        GetProcAddress(LoadLibraryA("d3d11.dll"), "D3D11On12CreateDevice");
    if (!on12) return 1;
    CHECK(on12(device,32,0,0,&queue,1,0,&aux,&context,&level));
    report("On12 level ",level);
    if (!aux || !context || level < 0xb000) return 1;
#endif
    CHECK(METHOD(device,36,HRESULT,UINT64,UINT,Ptr,Ptr*)(device,0,0,fenceID,&fence));
    CHECK(METHOD(queue,14,HRESULT,Ptr,UINT64)(queue,fence,42));
    for (UINT i = 0; i < 500; ++i) {
        UINT64 value = ((UINT64 (*)(Ptr))(*(Ptr **)fence)[8])(fence);
        if (value == 42) { report("DX12 fence ", (UINT)value); return 0; }
        Sleep(10);
    }
    return 1;
}

void mainCRTStartup(void) {
    int a = render11();
    int b = signal12();
    ExitProcess(a | (b << 1));
}
