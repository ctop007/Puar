#include <libproc.h>
#include <mach/mach_time.h>
#include <sys/resource.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
    struct rusage_info_v2 info = {0};
    if (argc != 2 || proc_pid_rusage(atoi(argv[1]), RUSAGE_INFO_V2, (rusage_info_t *)&info) != 0) return 1;
    mach_timebase_info_data_t base;
    if (mach_timebase_info(&base) != KERN_SUCCESS) return 1;
    // proc_pid_rusage CPU counters are Mach ticks. Apple Silicon uses a non-unit timebase.
    __uint128_t ticks = (__uint128_t)info.ri_user_time + info.ri_system_time;
    unsigned long long nanos = (unsigned long long)(ticks * base.numer / base.denom);
    printf("%llu %llu %llu %llu %llu\n", info.ri_phys_footprint, nanos, info.ri_diskio_byteswritten,
           info.ri_pkg_idle_wkups, info.ri_interrupt_wkups);
    return 0;
}
