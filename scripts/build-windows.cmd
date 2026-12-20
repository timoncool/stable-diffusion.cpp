@echo off
rem Windows x64 builds of stable-diffusion.cpp (fork timoncool/stable-diffusion.cpp, branch studio):
rem shared stable-diffusion.dll + prefixed sd-ggml.dll / sd-ggml-base.dll + runtime-dispatched CPU variants
rem (GGML_CPU_ALL_VARIANTS=ON, GGML_BACKEND_DL=ON, XCR0 OS-enable check) + GGML_LLAMAFILE=ON + GGML_OPENMP=ON +
rem GGML_CUDA_GRAPHS=ON (CUDA), no GGML_NATIVE, no NCCL, machine code only (no PTX).
rem   cuda13: CUDA 13.3 (sm 75/80/86/89/90/120a), static cudart, cuBLAS 13 from models\cuda13-runtime.
rem   cuda12: CUDA 12.9 (MSVC 14.44, sm 52/60/61/70/75/80/86/89/90/120a), static cudart, cuBLAS 12 from models\cuda12-runtime.
rem   vulkan: LunarG Vulkan SDK (system vulkan-1.dll).
rem   cpu:    CPU-only with all runtime-dispatched variants (from baseline x64 to AVX-512).
rem   scripts\build-windows.cmd <output folder> <build folder> [cuda13|cuda12|vulkan|cpu]
setlocal
set "OUT=%~1"
set "BUILD=%~2"
set "CUDA_ARGS="
set "BACKEND=%~3"
if "%BACKEND%"=="" set "BACKEND=cuda13"
if "%OUT%"=="" (echo [ERROR] output folder & exit /b 1)
if "%BUILD%"=="" (echo [ERROR] build folder & exit /b 1)
set VSLANG=1033
set "VCVARS=C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\VC\Auxiliary\Build\vcvars64.bat"
if /i not "%BACKEND%"=="cuda13" if /i not "%BACKEND%"=="cuda12" if /i not "%BACKEND%"=="vulkan" if /i not "%BACKEND%"=="cpu" (
  echo [ERROR] backend %BACKEND%: cuda13, cuda12, vulkan, or cpu
  exit /b 1
)
goto :setup_%BACKEND%

:setup_cuda13
set "CUDA_PATH=C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA\v13.3"
call "%VCVARS%" -vcvars_ver=14.44 >nul
set "PATH=%CUDA_PATH%\bin;%PATH%"
set "CUDA_ARGS=-DSD_CUDA=ON -DGGML_CUDA_NCCL=OFF -DGGML_CUDA_GRAPHS=ON -DCMAKE_CUDA_RUNTIME_LIBRARY=Static -DCMAKE_CUDA_FLAGS=-Wno-deprecated-gpu-targets -DCMAKE_CUDA_ARCHITECTURES=75-real;80-real;86-real;89-real;90-real;120a-real"
goto :configure

:setup_cuda12
set "CUDA_PATH=D:\Projects\_tools\cuda-12.9"
call "%VCVARS%" -vcvars_ver=14.44 >nul
set "PATH=D:\Projects\_tools\cuda-12.9\bin;%PATH%"
set "CUDA_ARGS=-DSD_CUDA=ON -DGGML_CUDA_NCCL=OFF -DGGML_CUDA_GRAPHS=ON -DCMAKE_CUDA_RUNTIME_LIBRARY=Static -DCMAKE_CUDA_FLAGS=-Wno-deprecated-gpu-targets -DCMAKE_CUDA_ARCHITECTURES=52-real;60-real;61-real;70-real;75-real;80-real;86-real;89-real;90-real;120a-real"
goto :configure

:setup_vulkan
set "VULKAN_SDK=C:\VulkanSDK\1.4.357.0"
call "%VCVARS%" >nul
set "FLAGS=-DSD_VULKAN=ON"
goto :configure

:setup_cpu
call "%VCVARS%" >nul
set "FLAGS=-DSD_CUDA=OFF -DSD_VULKAN=OFF -DCMAKE_DISABLE_FIND_PACKAGE_CUDAToolkit=ON"
goto :configure

:configure
where cl >nul 2>&1 || (echo [ERROR] MSVC is not set up for %BACKEND% & exit /b 1)
cd /d "%~dp0.."
for /f %%c in ('git rev-parse --short^=7 HEAD') do set "COMMIT=%%c"
rem Never reuse compiler detection or a precompiled header from an older ggml.
set VSLANG=1033
set "FRESH=--fresh"
set "CCACHE_ARGS="
where ccache >nul 2>&1 && set "CCACHE_ARGS=-DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache"
set "JOBS=24"
if defined CUDA_ARGS set "JOBS=18"
echo [..] source %COMMIT%, %BACKEND% (jobs %JOBS%)
if defined CUDA_ARGS (
  cmake %FRESH% -S . -B "%BUILD%" -G Ninja -DCMAKE_BUILD_TYPE=Release ^
    -DSD_BUILD_EXAMPLES=OFF -DSD_BUILD_SHARED_LIBS=ON -DSD_BUILD_SHARED_GGML_LIB=ON -DBUILD_SHARED_LIBS=ON ^
    -DGGML_BACKEND_DL=ON -DGGML_CPU_ALL_VARIANTS=ON -DSD_GGML_LIB_PREFIX=sd- ^
    -DGGML_NATIVE=OFF -DGGML_LLAMAFILE=ON -DGGML_OPENMP=ON ^
    -DCMAKE_C_COMPILER=cl -DCMAKE_CXX_COMPILER=cl %CCACHE_ARGS% ^
    "-DCUDAToolkit_ROOT=%CUDA_PATH%" "-DCMAKE_CUDA_COMPILER=%CUDA_PATH%\bin\nvcc.exe" ^
    %CUDA_ARGS% > "%OUT%-cmake.log" 2>&1 || (echo [ERROR] configure, see %OUT%-cmake.log & exit /b 1)
) else (
  cmake %FRESH% -S . -B "%BUILD%" -G Ninja -DCMAKE_BUILD_TYPE=Release ^
    -DSD_BUILD_EXAMPLES=OFF -DSD_BUILD_SHARED_LIBS=ON -DSD_BUILD_SHARED_GGML_LIB=ON -DBUILD_SHARED_LIBS=ON ^
    -DGGML_BACKEND_DL=ON -DGGML_CPU_ALL_VARIANTS=ON -DSD_GGML_LIB_PREFIX=sd- ^
    -DGGML_NATIVE=OFF -DGGML_LLAMAFILE=ON -DGGML_OPENMP=ON ^
    -DCMAKE_C_COMPILER=cl -DCMAKE_CXX_COMPILER=cl %CCACHE_ARGS% ^
    %FLAGS% > "%OUT%-cmake.log" 2>&1 || (echo [ERROR] configure, see %OUT%-cmake.log & exit /b 1)
)
echo [..] build (log %OUT%-build.log)
cmake --build "%BUILD%" -j %JOBS% > "%OUT%-build.log" 2>&1 || (echo [ERROR] build, see %OUT%-build.log & exit /b 1)
if /i "%BACKEND%"=="vulkan" (
  powershell -NoProfile -Command "foreach ($f in 'ggml\src\ggml-vulkan\vulkan-shaders.spv\matmul_bf16_cm1.spv','bin\ggml-vulkan.dll') { $p = Join-Path $env:BUILD $f; if (!(Test-Path -LiteralPath $p) -or ![Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($p)).Contains('SPV_KHR_bfloat16')) { throw ('Missing native BF16 shader in ' + $p) } }" || exit /b 1
)
if exist "%OUT%" (echo [ERROR] Use a new output directory & exit /b 1)
mkdir "%OUT%" || exit /b 1
for %%f in ("%BUILD%\bin\*.dll") do if exist "%%f" copy /y "%%f" "%OUT%\" >nul
if not exist "%OUT%\stable-diffusion.dll" (echo [ERROR] no stable-diffusion.dll in %BUILD%\bin & exit /b 1)
if not exist "%OUT%\sd-ggml.dll" (echo [ERROR] no sd-ggml.dll in %BUILD%\bin & exit /b 1)
if not exist "%OUT%\sd-ggml-base.dll" (echo [ERROR] no sd-ggml-base.dll in %BUILD%\bin & exit /b 1)
if exist "%OUT%\ggml.dll" (echo [ERROR] unprefixed ggml.dll present in %OUT% & exit /b 1)
if exist "%OUT%\ggml-base.dll" (echo [ERROR] unprefixed ggml-base.dll present in %OUT% & exit /b 1)
set "ZIP=%OUT%\..\sd-%COMMIT%-win-%BACKEND%-x64.zip"
powershell -NoProfile -Command "Compress-Archive -Force -Path '%OUT%\*' -DestinationPath '%ZIP%'" || exit /b 1
powershell -NoProfile -Command "(Get-FileHash -Algorithm SHA256 '%ZIP%').Hash.ToLower() + '  ' + (Get-Item '%ZIP%').Length"
echo [OK] %ZIP%
