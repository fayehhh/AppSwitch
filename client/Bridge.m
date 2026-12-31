#import <Foundation/Foundation.h>
#import <xpc/xpc.h>
#import "Bridge.h"
int32_t requestSwitch(int64_t op) {
    dispatch_semaphore_t s=dispatch_semaphore_create(0);
    xpc_connection_t c=xpc_connection_create_mach_service("local.community.AppSwitch.helper", dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),XPC_CONNECTION_MACH_SERVICE_PRIVILEGED);
    if(!c)return -1;
    xpc_connection_set_event_handler(c, ^(xpc_object_t event){});
    xpc_connection_activate(c);
    xpc_object_t m=xpc_dictionary_create(NULL,NULL,0);
    xpc_dictionary_set_int64(m,"op",op);
    __block int32_t code=-1;
    xpc_connection_send_message_with_reply(c,m,dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^(xpc_object_t reply){
        if(xpc_get_type(reply)==XPC_TYPE_DICTIONARY && xpc_connection_get_euid(c)==0 && xpc_dictionary_get_uint64(reply,"version")==2 && xpc_dictionary_get_value(reply,"status")){
            code=(int32_t)xpc_dictionary_get_int64(reply,"status");
        } else if(reply==XPC_ERROR_PEER_CODE_SIGNING_REQUIREMENT){code=-3;}
        dispatch_semaphore_signal(s);
    });
    long timeout=dispatch_semaphore_wait(s,dispatch_time(DISPATCH_TIME_NOW,(op==0?8LL:55LL)*NSEC_PER_SEC));
    xpc_connection_cancel(c);
    if(timeout)return -2;
    return code;
}
#import <libproc.h>
#include <signal.h>
#include <unistd.h>
int32_t stopUserHelper(int32_t pid,const char *path){
    if (pid<2 || getuid()==0 || getuid()!=geteuid() || pid==getpid() || !path || !strstr(path,".app/Contents/"))return -1;
    char buf[PROC_PIDPATHINFO_MAXSIZE]={0};
    struct proc_bsdinfo info={0};
    if(proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,sizeof(info))!=sizeof(info) ||
       info.pbi_uid!=getuid() || info.pbi_ruid!=getuid())return -1;
    if(proc_pidpath(pid,buf,sizeof(buf))<=0 || strcmp(buf,path)!=0)return -1;
    return kill(pid,SIGTERM);
}

#include <arpa/inet.h>
#include <stdlib.h>
int32_t localPids(int32_t *pids,int32_t capacity) {
    return proc_listallpids(pids,capacity*(int)sizeof(pid_t));
}
// Only local socket metadata. No connections or DNS lookups.
int32_t localPorts(int32_t pid,uint16_t match,LocalPortSink sink) {
    const int stride=sizeof(struct proc_fdinfo);
    int size=proc_pidinfo(pid,PROC_PIDLISTFDS,0,NULL,0);
    if(size<=0 || size>64*1024*1024)return -1;
    size+=64*stride;
    struct proc_fdinfo *fds=malloc(size);
    if(!fds)return -1;
    int len=proc_pidinfo(pid,PROC_PIDLISTFDS,0,fds,size);
    int result=len>0 && len<size ? 0 : -1;
    for(int j=0;j<len/stride;j++){
        if(fds[j].proc_fdtype!=PROX_FDTYPE_SOCKET)continue;
        struct socket_fdinfo socket={0};
        if(proc_pidfdinfo(pid,fds[j].proc_fd,PROC_PIDFDSOCKETINFO,&socket,sizeof(socket))!=sizeof(socket)){
            if(errno==EPERM || errno==EACCES)result=-1;
            continue;
        }
        struct socket_info *si=&socket.psi;
        if(si->soi_family!=AF_INET && si->soi_family!=AF_INET6)continue;
        struct in_sockinfo *ip=NULL;
        int kind=0;
        if(si->soi_kind==SOCKINFO_TCP && si->soi_protocol==IPPROTO_TCP){
            ip=&si->soi_proto.pri_tcp.tcpsi_ini;
            kind=si->soi_proto.pri_tcp.tcpsi_state==TSI_S_LISTEN ? 1:3;
        } else if(si->soi_kind==SOCKINFO_IN && si->soi_protocol==IPPROTO_UDP){
            ip=&si->soi_proto.pri_in;
            kind=2;
        }
        if(!ip)continue;
        uint16_t port=ntohs((uint16_t)ip->insi_lport);
        if(port && (!match || port==match))sink(port,kind,ip->insi_gencnt);
    }
    free(fds);
    return result;
}
uint64_t localOwner(int32_t pid,char *path,uint32_t capacity,int32_t *eligible) {
    *eligible=0;
    struct proc_bsdinfo b={0};
    if(pid<1 || proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&b,sizeof b)!=sizeof b)return 0;
    if(proc_pidpath(pid,path,capacity)<=0 || !path[0])return 0;
    uint64_t stamp=b.pbi_start_tvsec*1000000ULL+b.pbi_start_tvusec;
    if(pid<=1 || pid==getpid() || pid==getppid() || !getuid() || getuid()!=geteuid() ||
       b.pbi_uid!=getuid() || b.pbi_ruid!=getuid() || b.pbi_svuid!=getuid())return stamp;
    const char *blocked[]={"/System/","/usr/libexec/","/usr/sbin/","/sbin/","/Library/Apple/","/Library/PrivilegedHelperTools/","/usr/lib/"};
    for(unsigned i=0;i<sizeof(blocked)/sizeof(blocked[0]);i++)
        if(strncmp(path,blocked[i],strlen(blocked[i]))==0)return stamp;
    if(strstr(path,"/Contents/MacOS/AppSwitch") || !strcmp(path,"/usr/bin/login"))return stamp;
    *eligible=1;
    return stamp;
}
// Recheck the PID lifetime, executable, owner and socket immediately before the signal.
int32_t releaseLocalPort(int32_t pid,uint64_t start,const char *path,uint16_t port,int32_t kind,uint64_t generation,int32_t force){
    if(!start || !port || !path || pid<2)return -1;
    __block int found=0;
    localPorts(pid,port,^(uint16_t p,int32_t k,uint64_t g){
        if(p==port && k==kind && g==generation)found=1;
    });
    if(!found)return -2;
    int32_t eligible=0;
    char current[PROC_PIDPATHINFO_MAXSIZE]={0};
    if(localOwner(pid,current,sizeof current,&eligible)!=start || !eligible || strcmp(current,path)!=0)return -3;
    return kill(pid,force?SIGKILL:SIGTERM)==0 ? 0:-4;
}
