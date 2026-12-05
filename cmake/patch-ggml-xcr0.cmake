# Idempotently adds XCR0 (_xgetbv) OS-enablement checks to ggml x86 CPU feature scoring
# so AVX2/AVX-512/AMX variants never load when the OS/hypervisor has not enabled YMM/ZMM/AMX state.
set(_sd_cpu_feats "${SD_GGML_SOURCE_DIR}/src/ggml-cpu/arch/x86/cpu-feats.cpp")
if(EXISTS "${_sd_cpu_feats}")
    file(READ "${_sd_cpu_feats}" _sd_feats_src)
    string(FIND "${_sd_feats_src}" "os_enabled_states" _sd_has_xcr0)
    if(_sd_has_xcr0 EQUAL -1)
        set(_sd_old_block
"static int ggml_backend_cpu_x86_score() {
    // FIXME: this does not check for OS support

    int score = 1;
    cpuid_x86 is;

#ifdef GGML_FMA
    if (!is.FMA()) { return 0; }
    score += 1;
#endif
#ifdef GGML_F16C
    if (!is.F16C()) { return 0; }
    score += 1<<1;
#endif
#ifdef GGML_SSE42
    if (!is.SSE42()) { return 0; }
    score += 1<<2;
#endif
#ifdef GGML_BMI2
    if (!is.BMI2()) { return 0; }
    score += 1<<3;
#endif
#ifdef GGML_AVX
    if (!is.AVX()) { return 0; }
    score += 1<<4;
#endif
#ifdef GGML_AVX2
    if (!is.AVX2()) { return 0; }
    score += 1<<5;
#endif
#ifdef GGML_AVX_VNNI
    if (!is.AVX_VNNI()) { return 0; }
    score += 1<<6;
#endif
#ifdef GGML_AVX512
    if (!is.AVX512F()) { return 0; }
    if (!is.AVX512CD()) { return 0; }
    if (!is.AVX512VL()) { return 0; }
    if (!is.AVX512DQ()) { return 0; }
    if (!is.AVX512BW()) { return 0; }
    score += 1<<7;
#endif
#ifdef GGML_AVX512_VBMI
    if (!is.AVX512_VBMI()) { return 0; }
    score += 1<<8;
#endif
#ifdef GGML_AVX512_BF16
    if (!is.AVX512_BF16()) { return 0; }
    score += 1<<9;
#endif
#ifdef GGML_AVX512_VNNI
    if (!is.AVX512_VNNI()) { return 0; }
    score += 1<<10;
#endif
#ifdef GGML_AMX_INT8
    if (!is.AMX_INT8()) { return 0; }
    score += 1<<11;
#endif")
        set(_sd_new_block
"// The register states the OS saves and restores, from XCR0. An instruction set the CPU names is usable
// only when the OS has enabled its registers: a CPU that reports AVX-512 under an OS that has not
// enabled the ZMM state raises an illegal instruction on the first ZMM use.
static uint64_t os_enabled_states(cpuid_x86 & is) {
    if (!is.OSXSAVE()) { return 0; }
#ifdef _MSC_VER
    return _xgetbv(0);
#else
    uint32_t eax, edx;
    __asm__ volatile(\".byte 0x0f, 0x01, 0xd0\" : \"=a\"(eax), \"=d\"(edx) : \"c\"(0));
    return ((uint64_t) edx << 32) | eax;
#endif
}

static const uint64_t OS_YMM = 0x6;      // XMM and YMM
static const uint64_t OS_ZMM = 0xE6;     // and the opmasks, the upper halves of ZMM0-15, ZMM16-31
static const uint64_t OS_AMX = 0x60000;  // tile configuration and tile data

static int ggml_backend_cpu_x86_score() {
    int score = 1;
    cpuid_x86 is;
    const uint64_t os = os_enabled_states(is);
    const bool os_ymm = (os & OS_YMM) == OS_YMM;
    const bool os_zmm = (os & OS_ZMM) == OS_ZMM;
    const bool os_amx = (os & OS_AMX) == OS_AMX;
    (void) os_ymm; (void) os_zmm; (void) os_amx;

#ifdef GGML_FMA
    if (!is.FMA() || !os_ymm) { return 0; }
    score += 1;
#endif
#ifdef GGML_F16C
    if (!is.F16C() || !os_ymm) { return 0; }
    score += 1<<1;
#endif
#ifdef GGML_SSE42
    if (!is.SSE42()) { return 0; }
    score += 1<<2;
#endif
#ifdef GGML_BMI2
    if (!is.BMI2()) { return 0; }
    score += 1<<3;
#endif
#ifdef GGML_AVX
    if (!is.AVX() || !os_ymm) { return 0; }
    score += 1<<4;
#endif
#ifdef GGML_AVX2
    if (!is.AVX2() || !os_ymm) { return 0; }
    score += 1<<5;
#endif
#ifdef GGML_AVX_VNNI
    if (!is.AVX_VNNI() || !os_ymm) { return 0; }
    score += 1<<6;
#endif
#ifdef GGML_AVX512
    if (!os_zmm) { return 0; }
    if (!is.AVX512F()) { return 0; }
    if (!is.AVX512CD()) { return 0; }
    if (!is.AVX512VL()) { return 0; }
    if (!is.AVX512DQ()) { return 0; }
    if (!is.AVX512BW()) { return 0; }
    score += 1<<7;
#endif
#ifdef GGML_AVX512_VBMI
    if (!is.AVX512_VBMI() || !os_zmm) { return 0; }
    score += 1<<8;
#endif
#ifdef GGML_AVX512_BF16
    if (!is.AVX512_BF16() || !os_zmm) { return 0; }
    score += 1<<9;
#endif
#ifdef GGML_AVX512_VNNI
    if (!is.AVX512_VNNI() || !os_zmm) { return 0; }
    score += 1<<10;
#endif
#ifdef GGML_AMX_INT8
    if (!is.AMX_INT8() || !os_amx) { return 0; }
    score += 1<<11;
#endif")
        string(REPLACE "\r\n" "\n" _sd_feats_norm "${_sd_feats_src}")
        string(FIND "${_sd_feats_norm}" "${_sd_old_block}" _sd_block_pos)
        if(_sd_block_pos EQUAL -1)
            message(FATAL_ERROR "patch-ggml-xcr0: expected x86 score block not found in ${_sd_cpu_feats}")
        endif()
        string(REPLACE "${_sd_old_block}" "${_sd_new_block}" _sd_feats_patched "${_sd_feats_norm}")
        file(WRITE "${_sd_cpu_feats}" "${_sd_feats_patched}")
        message(STATUS "Applied XCR0 OS-support check to ${_sd_cpu_feats}")
    else()
        message(STATUS "XCR0 OS-support check already present in ${_sd_cpu_feats}")
    endif()
endif()
