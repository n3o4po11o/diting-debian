# Enable Mesa Rusticl on Adreno A730 (Debian 13 Mesa 25.0.7 requires explicit
# opt-in for freedreno), avoid IR3 early preamble shared-memory / strided-copy
# miscompilation, and isolate the Mesa shader cache from entries compiled
# without this flag.
export RUSTICL_ENABLE=freedreno
export IR3_SHADER_DEBUG=noearlypreamble
export MESA_SHADER_CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/diting-a730-noearly-v1"
