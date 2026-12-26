#include <windows.h>
#include <PortableDeviceApi.h>
#include <PortableDevice.h>
#include <wrl/client.h>
#include <initguid.h>
#include <WpdMtpExtensions.h>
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

struct Cursor {
    const std::vector<BYTE>& data; size_t at=0;
    bool u16(WORD& v){if(data.size()-at<2)return false; v=WORD(data[at])|(WORD(data[at+1])<<8); at+=2;return true;}
    bool u32(DWORD& v){WORD lo=0,hi=0;if(!u16(lo)||!u16(hi))return false;v=DWORD(lo)|(DWORD(hi)<<16);return true;}
    bool string(std::wstring* value=nullptr){
        if(at>=data.size())return false; unsigned n=data[at++];if(n==0){if(value)value->clear();return true;}
        if(size_t(n)*2>data.size()-at)return false;
        if(data[at+(n-1)*2]!=0||data[at+(n-1)*2+1]!=0)return false;
        if(value){value->clear();for(unsigned i=0;i+1<n;i++)value->push_back(wchar_t(WORD(data[at+i*2])|(WORD(data[at+i*2+1])<<8)));}
        at+=size_t(n)*2;return true;
    }
    bool array16(DWORD& n){if(!u32(n)||n>4096||size_t(n)*2>data.size()-at)return false;at+=size_t(n)*2;return true;}
};
static bool decodeIdentity(const std::vector<BYTE>& data,DWORD& properties){
    Cursor c{data};WORD w=0;DWORD d=0;std::wstring model,fw;
    if(!c.u16(w)||!c.u32(d)||!c.u16(w)||!c.string()||!c.u16(w))return false;
    if(!c.array16(d)||!c.array16(d)||!c.array16(properties)||!c.array16(d)||!c.array16(d))return false;
    if(!c.string()||!c.string(&model)||!c.string(&fw)||!c.string())return false; // discard serial
    return c.at==data.size() && model==L"X-M5" && fw==L"1.30";
}
static bool decoderTest(){
    std::vector<BYTE> b;auto u16=[&](WORD w){b.push_back(BYTE(w));b.push_back(BYTE(w>>8));};
    auto u32=[&](DWORD d){u16(WORD(d));u16(WORD(d>>16));};
    auto str=[&](std::wstring s){b.push_back(BYTE(s.size()+1));for(wchar_t ch:s)u16(WORD(ch));u16(0);};
    u16(100);u32(0);u16(100);b.push_back(0);u16(0);
    u32(0);u32(0);u32(1);u16(0xd18c);u32(0);u32(0);
    str(L"FUJIFILM");str(L"X-M5");str(L"1.30");str(L"SYNTHETIC");
    DWORD n=0;if(!decodeIdentity(b,n)||n!=1)return false;
    auto truncated=b;truncated.pop_back();if(decodeIdentity(truncated,n))return false;
    b.push_back(1);if(decodeIdentity(b,n))return false;return true;
}
static HRESULT metadataCommand(IPortableDevice* device,const PROPERTYKEY& key,IPortableDeviceValues* args,ComPtr<IPortableDeviceValues>& result){
    HRESULT h=args->SetGuidValue(WPD_PROPERTY_COMMON_COMMAND_CATEGORY,key.fmtid);if(FAILED(h))return h;
    h=args->SetUnsignedIntegerValue(WPD_PROPERTY_COMMON_COMMAND_ID,key.pid);if(FAILED(h))return h;
    h=device->SendCommand(0,args,&result);if(FAILED(h)||!result)return FAILED(h)?h:E_FAIL;
    HRESULT actual=E_FAIL;h=result->GetErrorValue(WPD_PROPERTY_COMMON_HRESULT,&actual);
    return FAILED(h)?h:actual;
}
static int getInfo(IPortableDevice* device){
    // Sole PTP opcode: standard GetDeviceInfo 0x1001. Empty parameter collection, no data-out.
    ComPtr<IPortableDeviceValues> begin,beginResult;
    ComPtr<IPortableDevicePropVariantCollection> params;
    HRESULT h=CoCreateInstance(CLSID_PortableDeviceValues,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&begin));if(FAILED(h))return 40;
    h=CoCreateInstance(CLSID_PortableDevicePropVariantCollection,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&params));if(FAILED(h))return 41;
    if(FAILED(begin->SetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_OPERATION_CODE,0x1001))||
       FAILED(begin->SetIPortableDevicePropVariantCollectionValue(WPD_PROPERTY_MTP_EXT_OPERATION_PARAMS,params.Get())))return 42;
    h=metadataCommand(device,WPD_COMMAND_MTP_EXT_EXECUTE_COMMAND_WITH_DATA_TO_READ,begin.Get(),beginResult);
    if(FAILED(h)){std::wcout<<L"GetDeviceInfo command rejected: 0x"<<std::hex<<static_cast<unsigned long>(h)<<L"\n";return 43;}
    CoString context;ULONGLONG total=0;
    if(FAILED(beginResult->GetStringValue(WPD_PROPERTY_MTP_EXT_TRANSFER_CONTEXT,&context.ptr))||!context.ptr||
       FAILED(beginResult->GetUnsignedLargeIntegerValue(WPD_PROPERTY_MTP_EXT_TRANSFER_TOTAL_DATA_SIZE,&total))||total==0||total>65536){
        std::wcout<<L"Missing or unsupported bounded transfer size. Closing without retry.\n";return 44;
    }
    const DWORD size=DWORD(total);std::vector<BYTE> zero(size,0);
    ComPtr<IPortableDeviceValues> read,readResult;
    if(FAILED(CoCreateInstance(CLSID_PortableDeviceValues,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&read)))||
       FAILED(read->SetStringValue(WPD_PROPERTY_MTP_EXT_TRANSFER_CONTEXT,context.ptr))||
       FAILED(read->SetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_TRANSFER_NUM_BYTES_TO_READ,size))||
       FAILED(read->SetBufferValue(WPD_PROPERTY_MTP_EXT_TRANSFER_DATA,zero.data(),size)))return 45;
    h=metadataCommand(device,WPD_COMMAND_MTP_EXT_READ_DATA,read.Get(),readResult);
    if(FAILED(h)){std::wcout<<L"GetDeviceInfo read rejected: 0x"<<std::hex<<static_cast<unsigned long>(h)<<L"\n";return 46;}
    BYTE* raw=nullptr;DWORD rawLen=0,actual=0;
    h=readResult->GetBufferValue(WPD_PROPERTY_MTP_EXT_TRANSFER_DATA,&raw,&rawLen);
    if(FAILED(h)||!raw||FAILED(readResult->GetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_TRANSFER_NUM_BYTES_READ,&actual))||actual!=size||rawLen<actual){
        if(raw)CoTaskMemFree(raw);std::wcout<<L"Short/malformed transfer; closing without retry.\n";return 47;
    }
    std::vector<BYTE> data(raw,raw+actual);SecureZeroMemory(raw,actual);CoTaskMemFree(raw);
    ComPtr<IPortableDeviceValues> end,endResult;
    if(FAILED(CoCreateInstance(CLSID_PortableDeviceValues,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&end)))||
       FAILED(end->SetStringValue(WPD_PROPERTY_MTP_EXT_TRANSFER_CONTEXT,context.ptr)))return 48;
    h=metadataCommand(device,WPD_COMMAND_MTP_EXT_END_DATA_TRANSFER,end.Get(),endResult);
    DWORD response=0;
    if(FAILED(h)||FAILED(endResult->GetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_RESPONSE_CODE,&response))||response!=0x2001){
        std::wcout<<L"GetDeviceInfo completion rejected: HRESULT=0x"<<std::hex<<static_cast<unsigned long>(h)<<L"; PTP=0x"<<response<<L"\n";return 49;
    }
    DWORD count=0;bool valid=decodeIdentity(data,count);SecureZeroMemory(data.data(),data.size());
    if(!valid){std::wcout<<L"PTP response OK, but identity dataset validation failed. No raw data logged.\n";return 50;}
    std::wcout<<L"PTP GetDeviceInfo accepted (0x2001); validated X-M5 firmware 1.30; advertised device properties="<<count<<L"; no serial or payload logged.\n";return 0;
}


static bool allowedProperty(DWORD property){return property>=0xd18c && property<=0xd1a4;}
static bool validName(const std::vector<BYTE>& data,std::wstring& name){
    if(data.empty())return false; unsigned n=data[0];
    if(data.size()!=1+size_t(n)*2)return false;name.clear();if(!n)return true;
    if(data[data.size()-2]||data[data.size()-1])return false;
    for(unsigned i=0;i+1<n;i++){WORD u=WORD(data[1+i*2])|(WORD(data[2+i*2])<<8);if(!u||(u>=0xd800&&u<=0xdfff))return false;name.push_back(wchar_t(u));}
    return true;
}
static bool word(const std::vector<BYTE>& data,WORD& value){if(data.size()!=2)return false;value=WORD(data[0])|(WORD(data[1])<<8);return true;}
static bool propertyTest(){
    WORD v=0;std::wstring s;return allowedProperty(0xd18c)&&allowedProperty(0xd1a4)&&!allowedProperty(0xd1a5)&&!allowedProperty(0xd18b)&&
        word({1,0},v)&&v==1&&!word({1},v)&&validName({2,'A',0,0,0},s)&&s==L"A"&&!validName({2,'A',0,1,0},s);
}
static bool readProperty(IPortableDevice* device,DWORD property,std::vector<BYTE>& data){
    if(!allowedProperty(property))return false;
    std::wcout<<L"Reading property 0x"<<std::hex<<property<<L"\n";
    ComPtr<IPortableDeviceValues> begin,beginResult;ComPtr<IPortableDevicePropVariantCollection> params;
    if(FAILED(CoCreateInstance(CLSID_PortableDeviceValues,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&begin)))||
       FAILED(CoCreateInstance(CLSID_PortableDevicePropVariantCollection,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&params))))return false;
    PROPVARIANT p;PropVariantInit(&p);p.vt=VT_UI4;p.ulVal=property;
    HRESULT h=params->Add(&p);PropVariantClear(&p);
    if(FAILED(h)||FAILED(begin->SetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_OPERATION_CODE,0x1015))||
       FAILED(begin->SetIPortableDevicePropVariantCollectionValue(WPD_PROPERTY_MTP_EXT_OPERATION_PARAMS,params.Get())))return false;
    h=metadataCommand(device,WPD_COMMAND_MTP_EXT_EXECUTE_COMMAND_WITH_DATA_TO_READ,begin.Get(),beginResult);
    if(FAILED(h)){std::wcout<<L"Property begin rejected HRESULT 0x"<<std::hex<<static_cast<unsigned long>(h)<<L"\n";return false;}
    CoString context;ULONGLONG total=0;
    if(FAILED(beginResult->GetStringValue(WPD_PROPERTY_MTP_EXT_TRANSFER_CONTEXT,&context.ptr))||!context.ptr||
       FAILED(beginResult->GetUnsignedLargeIntegerValue(WPD_PROPERTY_MTP_EXT_TRANSFER_TOTAL_DATA_SIZE,&total))||total==0||total>511)return false;
    const DWORD size=DWORD(total);std::vector<BYTE> zero(size,0);
    ComPtr<IPortableDeviceValues> read,readResult;
    if(FAILED(CoCreateInstance(CLSID_PortableDeviceValues,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&read)))||
       FAILED(read->SetStringValue(WPD_PROPERTY_MTP_EXT_TRANSFER_CONTEXT,context.ptr))||
       FAILED(read->SetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_TRANSFER_NUM_BYTES_TO_READ,size))||
       FAILED(read->SetBufferValue(WPD_PROPERTY_MTP_EXT_TRANSFER_DATA,zero.data(),size)))return false;
    h=metadataCommand(device,WPD_COMMAND_MTP_EXT_READ_DATA,read.Get(),readResult);
    if(FAILED(h))return false;
    BYTE* raw=nullptr;DWORD rawLen=0,actual=0;
    h=readResult->GetBufferValue(WPD_PROPERTY_MTP_EXT_TRANSFER_DATA,&raw,&rawLen);
    if(FAILED(h)||!raw||FAILED(readResult->GetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_TRANSFER_NUM_BYTES_READ,&actual))||actual!=size||rawLen<actual){if(raw)CoTaskMemFree(raw);return false;}
    data.assign(raw,raw+actual);SecureZeroMemory(raw,actual);CoTaskMemFree(raw);
    ComPtr<IPortableDeviceValues> end,endResult;
    if(FAILED(CoCreateInstance(CLSID_PortableDeviceValues,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&end)))||
       FAILED(end->SetStringValue(WPD_PROPERTY_MTP_EXT_TRANSFER_CONTEXT,context.ptr)))return false;
    h=metadataCommand(device,WPD_COMMAND_MTP_EXT_END_DATA_TRANSFER,end.Get(),endResult);
    DWORD response=0;
    if(FAILED(h)||FAILED(endResult->GetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_RESPONSE_CODE,&response))||response!=0x2001){
        std::wcout<<L"Property completion rejected: HRESULT=0x"<<std::hex<<static_cast<unsigned long>(h)<<L"; PTP=0x"<<response<<L"\n";return false;
    }
    return true;
}
static int readBank(IPortableDevice* device){
    // No selector writes; first and last selector must be the same known C1-C4.
    std::vector<BYTE> data;WORD before=0,after=0;
    if(!readProperty(device,0xd18c,data)||!word(data,before)||before<1||before>4){std::wcout<<L"Current selector not verified; stopped.\n";return 60;}
    std::wstring name;
    if(!readProperty(device,0xd18d,data)||!validName(data,name))return 61;
    std::vector<WORD> values;
    for(DWORD id=0xd18e;id<=0xd1a4;id++){
        WORD value=0;if(!readProperty(device,id,data)||!word(data,value)){std::wcout<<L"Incomplete bank read; stopped.\n";return 62;}values.push_back(value);
    }
    if(!readProperty(device,0xd18c,data)||!word(data,after)||before!=after){std::wcout<<L"Selector mismatch; no snapshot produced.\n";return 63;}
    std::wcout<<std::dec<<L"SNAPSHOT {\"schema\":\"fujifilm-current-bank-raw-v1\",\"camera\":\"X-M5\",\"firmware\":\"1.30\",\"selector\":"<<before<<L",\"name\":\"";
    for(wchar_t ch:name){std::wcout<<L"\\u";const wchar_t digits[]=L"0123456789abcdef"; for(int s=12;s>=0;s-=4)std::wcout<<digits[(WORD(ch)>>s)&15];}
    std::wcout<<L"\",\"rawWords\":{";
    for(size_t i=0;i<values.size();i++){if(i)std::wcout<<L",";std::wcout<<L"\""<<std::hex<<0xd18e+i<<L"\":"<<std::dec<<values[i];}
    std::wcout<<L"},\"selectorVerifiedUnchanged\":true}\n";return 0;
}


static bool allowedBank(WORD bank){return bank>=1&&bank<=4;}
static std::vector<BYTE> selectorPayload(WORD bank){if(!allowedBank(bank))return {};return {BYTE(bank),BYTE(bank>>8)};}
static bool selectorTests(){
    return selectorPayload(1)==std::vector<BYTE>{1,0}&&selectorPayload(4)==std::vector<BYTE>{4,0}&&selectorPayload(0).empty()&&selectorPayload(5).empty()&&selectorPayload(65535).empty();
}
static bool readSelector(IPortableDevice* device,WORD& v){
    std::vector<BYTE> d;return readProperty(device,0xd18c,d)&&word(d,v)&&allowedBank(v);
}
static bool selectBank(IPortableDevice* device,WORD target) {
    auto payload=selectorPayload(target); if(payload.size()!=2)return false;
    ComPtr<IPortableDeviceValues> begin,result;ComPtr<IPortableDevicePropVariantCollection> params;
    if(FAILED(CoCreateInstance(CLSID_PortableDeviceValues,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&begin)))||
       FAILED(CoCreateInstance(CLSID_PortableDevicePropVariantCollection,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&params))))return false;
    // Only SetDevicePropValue, only edit selector D18C, only two-byte C1-C4 value.
    PROPVARIANT p;PropVariantInit(&p);p.vt=VT_UI4;p.ulVal=0xd18c; HRESULT h=params->Add(&p);PropVariantClear(&p);
    if(FAILED(h)||FAILED(begin->SetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_OPERATION_CODE,0x1016))||
       FAILED(begin->SetIPortableDevicePropVariantCollectionValue(WPD_PROPERTY_MTP_EXT_OPERATION_PARAMS,params.Get()))||
       FAILED(begin->SetUnsignedLargeIntegerValue(WPD_PROPERTY_MTP_EXT_TRANSFER_TOTAL_DATA_SIZE,2)))return false;
    std::wcout<<std::dec<<L"Selecting C"<<target<<L" (edit selector only)\n"<<std::flush;
    h=metadataCommand(device,WPD_COMMAND_MTP_EXT_EXECUTE_COMMAND_WITH_DATA_TO_WRITE,begin.Get(),result);
    if(FAILED(h)){std::wcout<<L"Selector begin failed HRESULT 0x"<<std::hex<<static_cast<unsigned long>(h)<<L"\n";return false;}
    CoString context;
    if(FAILED(result->GetStringValue(WPD_PROPERTY_MTP_EXT_TRANSFER_CONTEXT,&context.ptr))||!context.ptr||!*context.ptr)return false;
    ComPtr<IPortableDeviceValues> write,wr;
    if(FAILED(CoCreateInstance(CLSID_PortableDeviceValues,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&write)))||
       FAILED(write->SetStringValue(WPD_PROPERTY_MTP_EXT_TRANSFER_CONTEXT,context.ptr))||
       FAILED(write->SetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_TRANSFER_NUM_BYTES_TO_WRITE,2))||
       FAILED(write->SetBufferValue(WPD_PROPERTY_MTP_EXT_TRANSFER_DATA,payload.data(),2)))return false;
    h=metadataCommand(device,WPD_COMMAND_MTP_EXT_WRITE_DATA,write.Get(),wr);
    DWORD written=0;if(FAILED(h)||FAILED(wr->GetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_TRANSFER_NUM_BYTES_WRITTEN,&written))||written!=2)return false;
    ComPtr<IPortableDeviceValues> end,er;
    if(FAILED(CoCreateInstance(CLSID_PortableDeviceValues,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&end)))||
       FAILED(end->SetStringValue(WPD_PROPERTY_MTP_EXT_TRANSFER_CONTEXT,context.ptr)))return false;
    h=metadataCommand(device,WPD_COMMAND_MTP_EXT_END_DATA_TRANSFER,end.Get(),er);
    DWORD response=0;if(FAILED(h)||FAILED(er->GetUnsignedIntegerValue(WPD_PROPERTY_MTP_EXT_RESPONSE_CODE,&response))||response!=0x2001){
       std::wcout<<L"Selector completion failed HRESULT=0x"<<std::hex<<static_cast<unsigned long>(h)<<L" PTP=0x"<<response<<L"\n";return false;
    }
    Sleep(100);WORD check=0;return readSelector(device,check)&&check==target;
}
struct BankSnapshot {WORD bank=0;std::wstring name;std::vector<WORD> words;};
static bool captureBank(IPortableDevice* device,WORD expected,BankSnapshot& result){
    WORD before=0,after=0;std::vector<BYTE> data;
    if(!readSelector(device,before)||before!=expected)return false;
    result.bank=before;if(!readProperty(device,0xd18d,data)||!validName(data,result.name))return false;
    for(DWORD id=0xd18e;id<=0xd1a4;id++){
        WORD v=0;if(!readProperty(device,id,data)||!word(data,v))return false;result.words.push_back(v);
    }
    return readSelector(device,after)&&after==before&&result.words.size()==23;
}
static bool sameBank(const BankSnapshot& a,const BankSnapshot& b){return a.bank==b.bank&&a.name==b.name&&a.words==b.words;}
static void emitBank(const BankSnapshot& bank){
    std::wcout<<std::dec<<L"{\"selector\":"<<bank.bank<<L",\"name\":\"";
    for(wchar_t ch:bank.name){std::wcout<<L"\\u";const wchar_t digits[]=L"0123456789abcdef";for(int s=12;s>=0;s-=4)std::wcout<<digits[(WORD(ch)>>s)&15];}
    std::wcout<<L"\",\"rawWords\":{";for(size_t i=0;i<bank.words.size();i++){if(i)std::wcout<<L",";std::wcout<<L"\""<<std::hex<<0xd18e+i<<L"\":"<<std::dec<<bank.words[i];}std::wcout<<L"}}";
}
static int readAllBanks(IPortableDevice* device){
    WORD original=0; if(!readSelector(device,original)||!allowedBank(original)){std::wcout<<L"Original selector outside C1-C4. No write attempted.\n";return 70;}
    BankSnapshot baseline;if(!captureBank(device,original,baseline)){std::wcout<<L"Original bank baseline incomplete; no write attempted.\n";return 71;}
    // Capture C2 first, then C1,C3,C4, then restore C2. No writes to settings/name.
    std::vector<BankSnapshot> results{baseline};
    for(WORD target=1;target<=4;target++){ if(target==original)continue;
        if(!selectBank(device,target)){std::wcout<<L"Selection uncertain. Stopping; original selector restoration NOT verified. No retry.\n";return 72;}
        BankSnapshot bank;if(!captureBank(device,target,bank)){std::wcout<<L"Capture failed. Stopping; original selector restoration NOT verified. No retry after uncertain transfer.\n";return 73;}
        results.push_back(std::move(bank));
    }
    if(!selectBank(device,original)){std::wcout<<L"Restoration failed or uncertain; stop, no retry.\n";return 74;}
    BankSnapshot verify;if(!captureBank(device,original,verify)||!sameBank(baseline,verify)){std::wcout<<L"Original bank selector/contents not fully verified. No complete snapshot.\n";return 75;}
    std::sort(results.begin(),results.end(),[](const BankSnapshot& a,const BankSnapshot& b){return a.bank<b.bank;});
    std::wcout<<L"SNAPSHOT {\"schema\":\"fujifilm-four-bank-raw-v1\",\"camera\":\"X-M5\",\"firmware\":\"1.30\",\"originalSelector\":"<<original<<L",\"selectorRestored\":true,\"originalBankVerifiedUnchanged\":true,\"banks\":[";
    for(size_t i=0;i<results.size();i++){if(i)std::wcout<<L",";emitBank(results[i]);}std::wcout<<L"]}\n";return 0;
}

static int inspect(){
    HANDLE mutex=CreateMutexW(nullptr,FALSE,L"Local\\FujifilmRecipeManagerDownload"); if(!mutex)return 81; struct Lock { HANDLE h; bool owned; ~Lock(){if(owned)ReleaseMutex(h);CloseHandle(h);} }; DWORD wait=WaitForSingleObject(mutex,0); Lock lock{mutex,wait==WAIT_OBJECT_0}; if(!lock.owned){if(wait==WAIT_ABANDONED)ReleaseMutex(mutex);return 82;}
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
    if(FAILED(client->SetStringValue(WPD_CLIENT_NAME,L"Fujifilm Recipe Manager metadata-only probe")) ||
       FAILED(client->SetUnsignedIntegerValue(WPD_CLIENT_DESIRED_ACCESS,GENERIC_READ | GENERIC_WRITE)) ||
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
    std::wcout<<L"Matched X-M5 firmware 1.30 using WPD identity properties in explicitly approved read/write-capable session.\n";

    int rc=readAllBanks(s.device.Get()); HRESULT closed=s.device->Close(); s.open=false; if(FAILED(closed)){std::wcout<<L"Session closure not confirmed.\n";return 76;} return rc;
}
int wmain(int argc,wchar_t** argv){
    if(argc==2 && std::wstring(argv[1])==L"--self-test"){
        // Does not initialize COM, enumerate devices or open a camera.
        if(!expectedUSB(L"USB#vid_04cb&pid_030c#synthetic") ||
           expectedUSB(L"USB#vid_04cb&pid_030d#synthetic") ||
           expectedUSB(L"USB#vid_1234&pid_030c#synthetic") || expectedUSB(L"USB#vid_04cb&pid_030c0#synthetic"))return 1;
        if(!decoderTest()||!propertyTest()||!selectorTests())return 3; std::wcout<<L"Device filter, identity decoder, and property decoder checks passed; no hardware access.\n";
        return 0;
    }
    if(argc==2 && std::wstring(argv[1])==L"--download-c1-c4")return inspect();
    std::wcerr<<L"Read-only probe. Run --self-test without hardware. --download-c1-c4 requires explicit physical test approval.\n";
    return 2;
}
