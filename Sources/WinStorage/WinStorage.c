#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <aclapi.h>
#include <sddl.h>
#include <stdint.h>
#include <stdlib.h>
#include <wchar.h>
#include <string.h>
#include "WinStorage.h"

/* Hold parent directory handles without delete sharing, top-down. This
   blocks ordinary concurrent directory renames, not hostile same-user code. */
typedef struct { HANDLE *dirs; size_t count; HANDLE file; } path_guard;
static TOKEN_USER *current_user(void);
static DWORD private_acl(HANDLE h, PSID user, BOOL directory);

static void close_guard(path_guard *g) {
    if(!g) return;
    if(g->file!=INVALID_HANDLE_VALUE) CloseHandle(g->file);
    while(g->count) CloseHandle(g->dirs[--g->count]);
    free(g->dirs); free(g);
}

static DWORD make_private_dir(const wchar_t *path) {
    TOKEN_USER *u=current_user(); LPWSTR sid=NULL; PSECURITY_DESCRIPTOR sd=NULL;
    if(!u) return ERROR_ACCESS_DENIED;
    wchar_t sddl[512]; DWORD e=ERROR_ACCESS_DENIED;
    if(ConvertSidToStringSidW(u->User.Sid,&sid) &&
       swprintf_s(sddl,512,L"O:%lsD:P(A;OICI;FA;;;%ls)(A;OICI;FA;;;SY)",sid,sid)>=0 &&
       ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl,SDDL_REVISION_1,&sd,NULL)) {
        SECURITY_ATTRIBUTES sa={sizeof(sa),sd,FALSE};
        e=CreateDirectoryW(path,&sa)?0:GetLastError();
    }
    if(sd) LocalFree(sd);
    if(sid) LocalFree(sid);
    free(u); return e;
}

static DWORD guard_path(const wchar_t *path, BOOL create, path_guard **out) {
    *out=NULL;
    size_t n=wcslen(path);
    if(n<4 || n>=32768 || path[1]!=L':' || path[2]!=L'\\' ||
       wcschr(path+2,L':') || wcschr(path,L'/')) return ERROR_INVALID_NAME;
    size_t parts=1; const wchar_t *start=path+3;
    for(const wchar_t *p=start;;++p) {
        if(*p==L'\\' || !*p) {
            if(p==start || p[-1]==L'.' || p[-1]==L' ') return ERROR_INVALID_NAME;
            if(!*p) break;
            ++parts; start=p+1;
        }
    }
    wchar_t drive[4]={path[0],L':',L'\\',0};
    DWORD flags=0;
    if(GetDriveTypeW(drive)!=DRIVE_FIXED ||
       !GetVolumeInformationW(drive,NULL,0,NULL,NULL,&flags,NULL,0) ||
       !(flags & FILE_PERSISTENT_ACLS)) return ERROR_NOT_SUPPORTED;
    path_guard *g=calloc(1,sizeof(*g));
    if(!g) return ERROR_OUTOFMEMORY;
    g->file=INVALID_HANDLE_VALUE;
    g->dirs=calloc(parts,sizeof(HANDLE));
    if(!g->dirs){close_guard(g);return ERROR_OUTOFMEMORY;}
    wchar_t *full=_wcsdup(path);
    if(!full){close_guard(g);return ERROR_OUTOFMEMORY;}
    DWORD e=0;
    for(wchar_t *p=full+3;*p;++p) {
        if(*p!=L'\\') continue;
        *p=0;
        BOOL created=FALSE;
        HANDLE h=CreateFileW(full,FILE_READ_ATTRIBUTES,
            FILE_SHARE_READ|FILE_SHARE_WRITE,NULL,OPEN_EXISTING,
            FILE_FLAG_BACKUP_SEMANTICS|FILE_FLAG_OPEN_REPARSE_POINT,NULL);
        if(h==INVALID_HANDLE_VALUE && GetLastError()==ERROR_FILE_NOT_FOUND && create) {
            e=make_private_dir(full);
            if(e==0 || e==ERROR_ALREADY_EXISTS) {
                created=TRUE; e=0;
                h=CreateFileW(full,FILE_READ_ATTRIBUTES|READ_CONTROL,
                    FILE_SHARE_READ|FILE_SHARE_WRITE,NULL,OPEN_EXISTING,
                    FILE_FLAG_BACKUP_SEMANTICS|FILE_FLAG_OPEN_REPARSE_POINT,NULL);
            }
        }
        *p=L'\\';
        if(e) break;
        if(h==INVALID_HANDLE_VALUE){e=GetLastError();break;}
        g->dirs[g->count++]=h;
        BY_HANDLE_FILE_INFORMATION i;
        if(!GetFileInformationByHandle(h,&i) ||
           !(i.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) ||
           (i.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT)) {
            e=ERROR_ACCESS_DENIED;break;
        }
        if(created) {
            TOKEN_USER *u=current_user();
            e=u?private_acl(h,u->User.Sid,TRUE):ERROR_ACCESS_DENIED;
            free(u); if(e) break;
        }
    }
    free(full);
    if(e){close_guard(g);return e;}
    *out=g; return 0;
}

static BOOL ordinary(HANDLE h) {
    BY_HANDLE_FILE_INFORMATION i;
    return GetFileType(h)==FILE_TYPE_DISK && GetFileInformationByHandle(h,&i) &&
        !(i.dwFileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT|FILE_ATTRIBUTE_DIRECTORY)) &&
        i.nNumberOfLinks==1;
}
uint32_t fr_lock(const uint16_t *path, void **out) {
    *out=NULL; path_guard *g=NULL;
    DWORD e=guard_path((const wchar_t*)path,TRUE,&g);
    if(e) return e;
    HANDLE h=CreateFileW((const wchar_t*)path,GENERIC_READ|GENERIC_WRITE,0,NULL,
        OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL|FILE_FLAG_OPEN_REPARSE_POINT,NULL);
    if(h==INVALID_HANDLE_VALUE){e=GetLastError();close_guard(g);return e;}
    g->file=h;
    if(!ordinary(h)){close_guard(g);return ERROR_ACCESS_DENIED;}
    *out=g; return 0;
}
void fr_unlock(void *h) { close_guard(h); }

uint32_t fr_check_regular(const uint16_t *path) {
    path_guard *g=NULL;
    DWORD e=guard_path((const wchar_t*)path,FALSE,&g);
    if(e) return e;
    HANDLE h=CreateFileW((const wchar_t*)path,FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,NULL,OPEN_EXISTING,
        FILE_FLAG_OPEN_REPARSE_POINT|FILE_FLAG_BACKUP_SEMANTICS,NULL);
    if(h==INVALID_HANDLE_VALUE) {
        e=GetLastError(); if(e==ERROR_FILE_NOT_FOUND) e=0;
    } else {e=ordinary(h)?0:ERROR_ACCESS_DENIED;CloseHandle(h);}
    close_guard(g); return e;
}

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
static DWORD private_acl(HANDLE h, PSID user, BOOL directory) {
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
           ace->Header.AceFlags!=(directory?(OBJECT_INHERIT_ACE|CONTAINER_INHERIT_ACE):0) || ace->Mask!=FILE_ALL_ACCESS) {ok=FALSE;break;}
        PSID sid=&ace->SidStart;
        if(EqualSid(sid,user) && !seenUser) seenUser=TRUE;
        else if(EqualSid(sid,systemBuffer) && !seenSystem) seenSystem=TRUE;
        else ok=FALSE;
    }
    LocalFree(sd);
    return ok && seenUser && seenSystem ? 0 : ERROR_ACCESS_DENIED;
}
uint32_t fr_verify_private(const uint16_t *path) {
    path_guard *g=NULL;
    DWORD e=guard_path((const wchar_t*)path,FALSE,&g);
    if(e) return e;
    TOKEN_USER *u=current_user();
    if(!u){close_guard(g);return ERROR_ACCESS_DENIED;}
    HANDLE h=CreateFileW((const wchar_t*)path,READ_CONTROL|FILE_READ_ATTRIBUTES,
                         FILE_SHARE_READ,NULL,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT,NULL);
    e=h==INVALID_HANDLE_VALUE ? GetLastError() :
        (!ordinary(h) ? ERROR_ACCESS_DENIED : private_acl(h,u->User.Sid,FALSE));
    if(h!=INVALID_HANDLE_VALUE) CloseHandle(h);
    free(u);close_guard(g);return e;
}
uint32_t fr_verify_private_directory(const uint16_t *path) {
    path_guard *g=NULL;
    DWORD e=guard_path((const wchar_t*)path,FALSE,&g);
    if(e) return e;
    TOKEN_USER *u=current_user();
    if(!u){close_guard(g);return ERROR_ACCESS_DENIED;}
    HANDLE h=CreateFileW((const wchar_t*)path,READ_CONTROL|FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ|FILE_SHARE_WRITE,NULL,OPEN_EXISTING,
        FILE_FLAG_OPEN_REPARSE_POINT|FILE_FLAG_BACKUP_SEMANTICS,NULL);
    BY_HANDLE_FILE_INFORMATION i;
    if(h==INVALID_HANDLE_VALUE) e=GetLastError();
    else {
        e=GetFileInformationByHandle(h,&i) &&
          (i.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) &&
          !(i.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT)
          ? private_acl(h,u->User.Sid,TRUE):ERROR_ACCESS_DENIED;
        CloseHandle(h);
    }
    free(u);close_guard(g);return e;
}

uint32_t fr_backup(const uint16_t *path,const uint8_t *bytes,size_t length) {
    path_guard *g=NULL;
    DWORD e=guard_path((const wchar_t*)path,TRUE,&g);
    if(e) return e;
    if(length>0xffffffffu){close_guard(g);return ERROR_INVALID_PARAMETER;}
    TOKEN_USER *u=current_user(); LPWSTR sid=NULL; PSECURITY_DESCRIPTOR sd=NULL;
    if(!u){close_guard(g);return ERROR_ACCESS_DENIED;}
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
    e=ordinary(h) ? private_acl(h,u->User.Sid,FALSE) : ERROR_ACCESS_DENIED;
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
    free(u);close_guard(g);return e;
}
