#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <aclapi.h>
#include <sddl.h>
#include <stdint.h>
#include <stdlib.h>
#include <wchar.h>
#include <string.h>
#include "WinStorage.h"

/* Local absolute paths only. Reject alternate streams, UNC, and reparse
   components. This is intended for the user's local app-data directory. */
static DWORD check_path(const wchar_t *path) {
    wchar_t full[32768], drive[4];
    DWORD n = GetFullPathNameW(path, 32768, full, NULL);
    if (!n || n >= 32768 || n < 4 || full[1] != L':' || full[2] != L'\\' ||
        wcschr(full + 2, L':')) return ERROR_INVALID_NAME;
    drive[0]=full[0]; drive[1]=L':'; drive[2]=L'\\'; drive[3]=0;
    DWORD flags=0;
    if (GetDriveTypeW(drive) != DRIVE_FIXED ||
        !GetVolumeInformationW(drive,NULL,0,NULL,NULL,&flags,NULL,0) ||
        !(flags & FILE_PERSISTENT_ACLS)) return ERROR_NOT_SUPPORTED;
    for (wchar_t *p=full+3; *p; ++p) {
        if (*p == L'\\') {
            *p=0;
            DWORD a=GetFileAttributesW(full);
            *p=L'\\';
            if (a==INVALID_FILE_ATTRIBUTES) return GetLastError();
            if (!(a & FILE_ATTRIBUTE_DIRECTORY) || (a & FILE_ATTRIBUTE_REPARSE_POINT))
                return ERROR_ACCESS_DENIED;
        }
    }
    DWORD a=GetFileAttributesW(full);
    if(a!=INVALID_FILE_ATTRIBUTES && (a & (FILE_ATTRIBUTE_REPARSE_POINT|FILE_ATTRIBUTE_DIRECTORY)))
        return ERROR_ACCESS_DENIED;
    return 0;
}
static BOOL ordinary(HANDLE h) {
    BY_HANDLE_FILE_INFORMATION i;
    return GetFileInformationByHandle(h,&i) &&
        !(i.dwFileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT|FILE_ATTRIBUTE_DIRECTORY)) &&
        i.nNumberOfLinks == 1;
}
uint32_t fr_lock(const uint16_t *path, void **out) {
    *out=NULL;
    DWORD e=check_path((const wchar_t*)path);
    if(e) return e;
    HANDLE h=CreateFileW((const wchar_t*)path,GENERIC_READ|GENERIC_WRITE,0,NULL,
        OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL|FILE_FLAG_OPEN_REPARSE_POINT,NULL);
    if(h==INVALID_HANDLE_VALUE) return GetLastError();
    if(!ordinary(h)){CloseHandle(h);return ERROR_ACCESS_DENIED;}
    *out=h; return 0;
}
void fr_unlock(void *h) { if(h) CloseHandle(h); }

static TOKEN_USER *current_user(void) {
    HANDLE token=NULL; DWORD n=0; TOKEN_USER *u=NULL;
    if(!OpenProcessToken(GetCurrentProcess(),TOKEN_QUERY,&token)) return NULL;
    GetTokenInformation(token,TokenUser,NULL,0,&n);
    if(n) {
        u=malloc(n);
        if(u && !GetTokenInformation(token,TokenUser,u,n,&n)){free(u);u=NULL;}
    }
    CloseHandle(token); return u;
}
static DWORD private_acl(HANDLE h, PSID user) {
    PSECURITY_DESCRIPTOR sd=NULL; PACL acl=NULL; PSID owner=NULL;
    DWORD e=GetSecurityInfo(h,SE_FILE_OBJECT,OWNER_SECURITY_INFORMATION|DACL_SECURITY_INFORMATION,
                            &owner,NULL,&acl,NULL,&sd);
    if(e) return e;
    SECURITY_DESCRIPTOR_CONTROL ctrl=0; DWORD rev=0;
    BYTE systemBuffer[SECURITY_MAX_SID_SIZE]; DWORD size=sizeof(systemBuffer);
    BOOL ok=owner && EqualSid(owner,user) && acl && IsValidAcl(acl) &&
        GetSecurityDescriptorControl(sd,&ctrl,&rev) && (ctrl & SE_DACL_PROTECTED) &&
        CreateWellKnownSid(WinLocalSystemSid,NULL,systemBuffer,&size) && acl->AceCount==2;
    BOOL seenUser=FALSE, seenSystem=FALSE;
    for(DWORD i=0;ok && i<acl->AceCount;i++) {
        ACCESS_ALLOWED_ACE *ace=NULL;
        if(!GetAce(acl,i,(void**)&ace) || ace->Header.AceType!=ACCESS_ALLOWED_ACE_TYPE ||
           ace->Header.AceFlags!=0 || ace->Mask!=FILE_ALL_ACCESS) {ok=FALSE;break;}
        PSID sid=&ace->SidStart;
        if(EqualSid(sid,user) && !seenUser) seenUser=TRUE;
        else if(EqualSid(sid,systemBuffer) && !seenSystem) seenSystem=TRUE;
        else ok=FALSE;
    }
    LocalFree(sd);
    return ok && seenUser && seenSystem ? 0 : ERROR_ACCESS_DENIED;
}
uint32_t fr_verify_private(const uint16_t *path) {
    DWORD e=check_path((const wchar_t*)path);
    if(e) return e;
    TOKEN_USER *u=current_user();
    if(!u) return ERROR_ACCESS_DENIED;
    HANDLE h=CreateFileW((const wchar_t*)path,READ_CONTROL|FILE_READ_ATTRIBUTES,
                         FILE_SHARE_READ,NULL,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT,NULL);
    e=h==INVALID_HANDLE_VALUE ? GetLastError() :
        (!ordinary(h) ? ERROR_ACCESS_DENIED : private_acl(h,u->User.Sid));
    if(h!=INVALID_HANDLE_VALUE) CloseHandle(h);
    free(u);return e;
}
uint32_t fr_backup(const uint16_t *path,const uint8_t *bytes,size_t length) {
    DWORD e=check_path((const wchar_t*)path);
    if(e) return e;
    if(length>0xffffffffu) return ERROR_INVALID_PARAMETER;
    TOKEN_USER *u=current_user(); LPWSTR sid=NULL; PSECURITY_DESCRIPTOR sd=NULL;
    if(!u) return ERROR_ACCESS_DENIED;
    wchar_t sddl[512]; HANDLE h=INVALID_HANDLE_VALUE;
    if(!ConvertSidToStringSidW(u->User.Sid,&sid) ||
       swprintf_s(sddl,512,L"O:%lsD:P(A;;FA;;;%ls)(A;;FA;;;SY)",sid,sid)<0 ||
       !ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl,SDDL_REVISION_1,&sd,NULL)) {
        e=ERROR_ACCESS_DENIED; goto done;
    }
    SECURITY_ATTRIBUTES sa={sizeof(sa),sd,FALSE};
    h=CreateFileW((const wchar_t*)path,GENERIC_READ|GENERIC_WRITE|DELETE,0,&sa,
        CREATE_NEW,FILE_ATTRIBUTE_NORMAL|FILE_FLAG_OPEN_REPARSE_POINT,NULL);
    if(h==INVALID_HANDLE_VALUE){e=GetLastError();goto done;}
    e=ordinary(h) ? private_acl(h,u->User.Sid) : ERROR_ACCESS_DENIED;
    DWORD count=0;
    if(!e && (!WriteFile(h,bytes,(DWORD)length,&count,NULL) || count!=length ||
              !FlushFileBuffers(h))) e=ERROR_WRITE_FAULT;
    if(!e) {
        LARGE_INTEGER zero;zero.QuadPart=0;
        if(!SetFilePointerEx(h,zero,NULL,FILE_BEGIN)) e=GetLastError();
        uint8_t buffer[4096];size_t offset=0;
        while(!e && offset<length) {
            DWORD chunk=(DWORD)((length-offset)>sizeof(buffer)?sizeof(buffer):(length-offset));
            if(!ReadFile(h,buffer,chunk,&count,NULL)||count!=chunk||memcmp(buffer,bytes+offset,chunk))
                e=ERROR_READ_FAULT;
            else offset+=count;
        }
        if(!e && (!ReadFile(h,buffer,1,&count,NULL)||count!=0)) e=ERROR_READ_FAULT;
    }
    if(e) {
        FILE_DISPOSITION_INFO disposition={TRUE};
        SetFileInformationByHandle(h,FileDispositionInfo,&disposition,sizeof(disposition));
    }
done:
    if(h!=INVALID_HANDLE_VALUE) CloseHandle(h);
    if(sd) LocalFree(sd);
    if(sid) LocalFree(sid);
    free(u);return e;
}
