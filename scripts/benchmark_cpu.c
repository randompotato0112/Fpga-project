#define _GNU_SOURCE
#ifdef __linux__
#include <linux/perf_event.h>
#include <sys/syscall.h>
#include <unistd.h>
#endif
#include <stdint.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#ifdef __x86_64__
#include <x86intrin.h>
#endif
#ifndef N
#define N 4
#endif
enum { M=N*N, T=64, ROUNDS=20000 };
static int8_t a[T][M], w[T][M], expected[T][M], out[T][M];
static int32_t bias[T][N];
static unsigned cfg[T];
static FILE *open_hex(const char *name) {
    char path[128];
    snprintf(path,sizeof path,"vectors/%d/%s.hex",N,name);
    FILE *f=fopen(path,"r");
    if (!f) { perror(path); exit(1); }
    return f;
}
static unsigned read_hex(FILE *f) {
    unsigned x;
    if (fscanf(f,"%x",&x)!=1) {fprintf(stderr,"bad vector\n");exit(1);}
    return x;
}
static void read_matrix(const char *name, int8_t arr[T][M]) {
    FILE *f=open_hex(name);
    for(int t=0;t<T;t++) for(int i=0;i<M;i++) arr[t][i]=(int8_t)read_hex(f);
    fclose(f);
}
static __attribute__((noinline)) void layer(int t) {
    for(int i=0;i<N;i++) for(int j=0;j<N;j++) {
        int32_t sum=0;
        for(int k=0;k<N;k++) sum+=(int32_t)a[t][i*N+k]*w[t][k*N+j];
        int32_t v=(int32_t)((uint32_t)sum+(uint32_t)bias[t][j]);
        v >>= cfg[t]&31;
        if((cfg[t]&32) && v<0) v=0;
        out[t][i*N+j]=(int8_t)(v>127?127:v< -128?-128:v);
    }
}
static uint64_t ns(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC,&t);
    return (uint64_t)t.tv_sec*1000000000+t.tv_nsec;
}
#ifdef __x86_64__
static uint64_t ticks(void) {
    _mm_lfence();
    uint64_t v=__rdtsc();
    _mm_lfence();
    return v;
}
#endif
static int open_counter(void) {
#ifdef __linux__
    struct perf_event_attr attr = {
        .type=PERF_TYPE_HARDWARE, .size=sizeof attr, .config=PERF_COUNT_HW_CPU_CYCLES,
        .exclude_kernel=1, .exclude_hv=1,
        .read_format=PERF_FORMAT_TOTAL_TIME_ENABLED|PERF_FORMAT_TOTAL_TIME_RUNNING
    };
    return (int)syscall(SYS_perf_event_open,&attr,0,-1,-1,0);
#else
    return -1;
#endif
}
struct counts { uint64_t cycles, enabled, running; };
static struct counts snapshot(int fd) {
    struct counts v={0};
#ifdef __linux__
    if(fd>=0 && read(fd,&v,sizeof v)!=(ssize_t)sizeof v) return (struct counts){0};
#else
    (void)fd;
#endif
    return v;
}
// Walk handshakes through the no-stall schedule and verify byte lane order.
static int schedule(int lanes, int reuse) {
    int clock=0;
    uint64_t word;
    if (reuse && memcmp(w[0],w[1],M)) exit(1);
    for (int stage=reuse;stage<3;stage++) {
        if (stage==2) for (int tick=0;tick<3*N-2;tick++) clock++;
        const int8_t *src=stage==0?w[0]:stage==1?a[reuse]:expected[reuse];
        for (int i=0;i<M;i+=lanes) {
            word=0;
            for (int j=0;j<lanes;j++) word|=(uint64_t)(uint8_t)src[i+j]<<(8*j);
            for (int j=0;j<lanes;j++) if ((int8_t)(word>>(8*j))!=src[i+j]) exit(1);
            clock++;
        }
    }
    return clock;
}
int main(void) {
    read_matrix("inputs",a); read_matrix("weights",w); read_matrix("golden_expected",expected);
    FILE *b=open_hex("bias"), *c=open_hex("config");
    for(int t=0;t<T;t++) {
        cfg[t]=read_hex(c);
        for(int j=0;j<N;j++) bias[t][j]=(int32_t)read_hex(b);
        layer(t);
        for(int j=0;j<M;j++) if(out[t][j]!=expected[t][j]) {
            fprintf(stderr,"FAIL tile %d byte %d\n",t,j);return 1;
        }
    }
    fclose(b); fclose(c);
    double best=1e30, best_ticks=0, best_cycles=0;
    int fd=open_counter();
    for(int sample=0;sample<5;sample++) {
        struct counts before=snapshot(fd);
        uint64_t begin=ns();
#ifdef __x86_64__
        uint64_t start=ticks();
#endif
        for(int r=0;r<ROUNDS;r++) {
            for(int t=0;t<T;t++) layer(t);
            __asm__ volatile("" ::: "memory");
        }
#ifdef __x86_64__
        uint64_t delta=ticks()-start;
#endif
        double elapsed=(ns()-begin)/(double)(T*ROUNDS);
        struct counts after=snapshot(fd);
        if(elapsed<best) {
            best_cycles=0;
            if(after.running>before.running && after.cycles>before.cycles)
                best_cycles=(after.cycles-before.cycles)/(double)(T*ROUNDS)
                    * (after.enabled-before.enabled)/(after.running-before.running);
            best=elapsed;
#ifdef __x86_64__
            best_ticks=delta/(double)(T*ROUNDS);
#endif
        }
    }
    for (int lanes=1;lanes<=8;lanes=lanes==1?4:lanes*2)
        printf("width=%d full=%d reuse=%d\n",8*lanes,schedule(lanes,0),schedule(lanes,1));
    int cycles=schedule(N==8?8:1,0);
    printf("PASS N=%d bytes=%d cpu_ns=%.3f ideal_clocks=%d break_even_MHz=%.2f",
           N,T*M,best,cycles,cycles*1000/best);
    if(best_ticks) printf(" TSC_ticks=%.2f ticks_per_RTL_clock=%.3f",best_ticks,best_ticks/cycles);
    if(best_cycles) printf(" cpu_cycles=%.2f cycle_ratio=%.3f",best_cycles,best_cycles/cycles);
    puts("");
#ifdef __linux__
    if(fd>=0) close(fd);
#endif
    return 0;
}
