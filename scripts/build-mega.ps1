$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot/..").Path
$build=New-Item -ItemType Directory -Force "$root/build/mega"
function Invoke-CheckedTool($program, [string[]] $arguments) {
    & $program @arguments
    if ($LASTEXITCODE) { throw "$program failed ($LASTEXITCODE)" }
}
function Get-PinnedSource($repo,$rev,$path) {
    Invoke-CheckedTool git @('init','-q',$path)
    Invoke-CheckedTool git @('-C',$path,'fetch','--depth=1',"https://github.com/$repo.git",$rev)
    Invoke-CheckedTool git @('-C',$path,'checkout','--detach','--force',$rev)
}
$sdk="$build/sdk"
$vcpkg="$build/vcpkg"
Get-PinnedSource meganz/sdk c9b4bb1648595a27a566f0854694332bca58dd78 $sdk
Get-PinnedSource microsoft/vcpkg (Get-Content "$sdk/vcpkg.json" -Raw | ConvertFrom-Json).'builtin-baseline' $vcpkg
Invoke-CheckedTool "$vcpkg/bootstrap-vcpkg.bat" @('-disableMetrics')
Copy-Item "$root/native/mega/main.cpp" "$sdk/eri-mega.cpp"
@"
 
add_executable(eri-mega eri-mega.cpp)
target_compile_features(eri-mega PRIVATE cxx_std_20)
target_compile_definitions(eri-mega PRIVATE HAVE_LIBUV)
target_link_libraries(eri-mega PRIVATE MEGA::SDKlib)
set_target_properties(eri-mega PROPERTIES RUNTIME_OUTPUT_DIRECTORY_RELEASE "$(("$build/bin").Replace('\','/'))")
"@ | Add-Content "$sdk/CMakeLists.txt" -Encoding ascii
Invoke-CheckedTool cmake @('-S',$sdk,'-B',"$build/out",'-A','x64',"-DVCPKG_ROOT=$vcpkg",'-DUSE_LIBUV=ON','-DENABLE_SYNC=OFF','-DENABLE_SDKLIB_TESTS=OFF','-DENABLE_SDKLIB_EXAMPLES=OFF','-DENABLE_SDKLIB_WERROR=OFF','-DUSE_PDFIUM=OFF','-DUSE_FREEIMAGE=OFF','-DUSE_FFMPEG=OFF','-DENABLE_ISOLATED_GFX=OFF','-DENABLE_CHAT=OFF')
Invoke-CheckedTool cmake @('--build',"$build/out",'--config','Release','--target','eri-mega','--parallel','3')
Copy-Item "$sdk/LICENSE" "$build/bin/MEGA-LICENSE.txt"
Get-ChildItem "$build/out/vcpkg_installed/*/share/*/copyright" | ForEach-Object {
    Copy-Item $_.FullName "$build/bin/MEGA-$($_.Directory.Name)-copyright.txt"
}
