static inline uint32_t nvmtl_cpu_write_number(uint32_t raw, uint32_t gpuLocks)
{
    return raw - gpuLocks;
}
