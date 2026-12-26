#include <windows.h>
#include <PortableDeviceApi.h>
#include <PortableDevice.h>
#include <wrl/client.h>
#include <algorithm>
#include <cwctype>
#include <iostream>
#include <string>
#include <vector>

using Microsoft::WRL::ComPtr;
static bool expectedUSB(const std::wstring& id) {
    std::wstring upper=id;
    std::transform(upper.begin(),upper.end(),upper.begin(),[](wchar_t ch){return std::towupper(ch);});
    const std::wstring token=L"VID_04CB&PID_030C";
    const auto at=upper.find(token);
    if(at==std::wstring::npos)return false;
    const auto end=at+token.size();
    const bool left=at==0 || upper[at-1]==L'#' || upper[at-1]==L'\\' || upper[at-1]==L'&';
    const bool right=end==upper.size() || upper[end]==L'#' || upper[end]==L'\\' || upper[end]==L'&';
    return left && right;
}
struct CoString {
    LPWSTR ptr=nullptr;
    ~CoString(){CoTaskMemFree(ptr);}
    CoString()=default;
    CoString(const CoString&)=delete;
    CoString& operator=(const CoString&)=delete;
};
struct Devices {
    std::vector<LPWSTR> ids;
    ~Devices(){for(auto p:ids)CoTaskMemFree(p);}
};
struct Apartment { HRESULT result=CoInitializeEx(nullptr,COINIT_MULTITHREADED); ~Apartment(){if(SUCCEEDED(result))CoUninitialize();} };
struct Session {
    ComPtr<IPortableDevice> device;
    bool open=false;
    ~Session(){if(open)device->Close();}
};
static int inspect(){
    Apartment apt;
    if(FAILED(apt.result))return 10;
    ComPtr<IPortableDeviceManager> manager;
    HRESULT hr=CoCreateInstance(CLSID_PortableDeviceManager,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&manager));
    if(FAILED(hr))return 11;
    DWORD count=0;
    if(FAILED(manager->GetDevices(nullptr,&count)) || count==0 || count>128)return 12;
    Devices devices;devices.ids.resize(count,nullptr);
    DWORD capacity=count;
    if(FAILED(manager->GetDevices(devices.ids.data(),&count)) || count>capacity)return 13;
    std::vector<std::wstring> matches;
    for(DWORD i=0;i<count;i++)if(devices.ids[i] && expectedUSB(devices.ids[i]))matches.emplace_back(devices.ids[i]);
    if(matches.size()!=1)return 14;
    Session s;
    if(FAILED(CoCreateInstance(CLSID_PortableDeviceFTM,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&s.device))))return 15;
    ComPtr<IPortableDeviceValues> client;
    if(FAILED(CoCreateInstance(CLSID_PortableDeviceValues,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&client))))return 16;
    if(FAILED(client->SetStringValue(WPD_CLIENT_NAME,L"Fujifilm Recipe Manager read-only probe")) ||
       FAILED(client->SetUnsignedIntegerValue(WPD_CLIENT_DESIRED_ACCESS,GENERIC_READ)) ||
       FAILED(client->SetUnsignedIntegerValue(WPD_CLIENT_SHARE_MODE,0)))return 17;
    if(FAILED(s.device->Open(matches[0].c_str(),client.Get())))return 18;
    s.open=true;
    ComPtr<IPortableDeviceContent> content;
    ComPtr<IPortableDeviceProperties> props;
    ComPtr<IPortableDeviceKeyCollection> keys;
    ComPtr<IPortableDeviceValues> values;
    if(FAILED(s.device->Content(&content)) || FAILED(content->Properties(&props)) ||
       FAILED(CoCreateInstance(CLSID_PortableDeviceKeyCollection,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&keys))))return 19;
    if(FAILED(keys->Add(WPD_DEVICE_MANUFACTURER)) || FAILED(keys->Add(WPD_DEVICE_MODEL)) ||
       FAILED(keys->Add(WPD_DEVICE_FIRMWARE_VERSION)) ||
       FAILED(props->GetValues(WPD_DEVICE_OBJECT_ID,keys.Get(),&values)))return 20;
    CoString maker,model,firmware;
    if(FAILED(values->GetStringValue(WPD_DEVICE_MANUFACTURER,&maker.ptr)) ||
       FAILED(values->GetStringValue(WPD_DEVICE_MODEL,&model.ptr)) ||
       FAILED(values->GetStringValue(WPD_DEVICE_FIRMWARE_VERSION,&firmware.ptr)) ||
       !maker.ptr || !model.ptr || !firmware.ptr)return 21;
    std::wstring modelName=model.ptr;
    std::transform(modelName.begin(),modelName.end(),modelName.begin(),[](wchar_t ch){return std::towupper(ch);});
    if(modelName!=L"X-M5" || std::wstring(firmware.ptr)!=L"1.30")return 22;
    // No serial number, PnP identifier, card content, or vendor opcodes emitted.
    std::wcout<<L"Matched X-M5 firmware 1.30 using read-only WPD identity properties.\n";
    return 0;
}
int wmain(int argc,wchar_t** argv){
    if(argc==2 && std::wstring(argv[1])==L"--self-test"){
        // Does not initialize COM, enumerate devices or open a camera.
        if(!expectedUSB(L"USB#vid_04cb&pid_030c#synthetic") ||
           expectedUSB(L"USB#vid_04cb&pid_030d#synthetic") ||
           expectedUSB(L"USB#vid_1234&pid_030c#synthetic") || expectedUSB(L"USB#vid_04cb&pid_030c0#synthetic"))return 1;
        std::wcout<<L"4 synthetic device filter checks passed; no device access.\n";
        return 0;
    }
    if(argc==2 && std::wstring(argv[1])==L"--inspect-xm5")return inspect();
    std::wcerr<<L"Read-only probe. Run --self-test without hardware. --inspect-xm5 requires explicit physical test approval.\n";
    return 2;
}
