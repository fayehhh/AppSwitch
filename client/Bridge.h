#include <stdint.h>
int32_t requestSwitch(int64_t op);
int32_t stopUserHelper(int32_t pid,const char *path);
typedef void (^LocalPortSink)(uint16_t number, int32_t kind, uint64_t generation);
int32_t localPorts(int32_t pid, uint16_t match, LocalPortSink sink);
int32_t localPids(int32_t *pids,int32_t capacity);
uint64_t localOwner(int32_t pid, char *path, uint32_t capacity, int32_t *eligible);
int32_t releaseLocalPort(int32_t pid,uint64_t start,const char *path,uint16_t port,int32_t kind,uint64_t generation,int32_t force);
