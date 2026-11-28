using SPIRV, Test

module SourceRecoveryConflict
export Vec4
struct Vec4 end
end

module SourceRecoveryKernels
using SPIRV, ..SourceRecoveryConflict

function ambiguous!(out::Mutable{Arr{2,SPIRV.Vec4}})
  out[1] = Vec4(1f0, 0f0, 0f0, 1f0)
  out[2] = Vec4(0f0, 1f0, 0f0, 1f0)
  return nothing
end

function explicit!(out::Mutable{Arr{2,SPIRV.Vec4}})
  out[1] = SPIRV.Vec4(1f0, 0f0, 0f0, 1f0)
  out[2] = SPIRV.Vec4(0f0, 1f0, 0f0, 1f0)
  return nothing
end

# Force non-inlineability independently of Julia's cost heuristics. A constant
# return value must not cause the output write to disappear.
@noinline function store!(out::Mutable{SPIRV.Vec4})
  out[] = SPIRV.Vec4(1f0, 0f0, 0f0, 1f0)
  return nothing
end

empty_shader() = nothing
end

@testset "Inferred source recovery" begin
  @test_throws "undefined global reference" @fragment SourceRecoveryKernels.ambiguous!(::Mutable{Arr{2,SPIRV.Vec4}}::Output)
  @test !isdefined(SourceRecoveryKernels, :Vec4)

  shader = @fragment SourceRecoveryKernels.explicit!(::Mutable{Arr{2,SPIRV.Vec4}}::Output)
  @test count(inst -> inst.opcode == SPIRV.OpStore, SPIRV.Module(shader).instructions) == 2

  shader = @fragment SourceRecoveryKernels.store!(::Mutable{SPIRV.Vec4}::Output)
  @test count(inst -> inst.opcode == SPIRV.OpStore, SPIRV.Module(shader).instructions) == 1
  ci = SPIRV.retrieve_code_instance(shader.info.interp, shader.info.mi)
  @test !Core.Compiler.use_const_api(ci)
  @test !Core.Compiler.is_inlineable(SPIRV.inferred_code(shader.info.interp, ci))

  # Missing source for a non-constant-ABI kernel must fail instead of silently
  # turning into a no-op. Restore the cache entry after testing the fallback.
  src = ci.inferred
  try
    @atomic ci.inferred = nothing
    @test_throws "No inferred source available" SPIRV.inferred_code(shader.info.interp, ci)
  finally
    @atomic ci.inferred = src
  end

  shader = @compute SourceRecoveryKernels.empty_shader()
  ci = SPIRV.retrieve_code_instance(shader.info.interp, shader.info.mi)
  @test Core.Compiler.use_const_api(ci)
  @test SPIRV.inferred_code(shader.info.interp, ci).code == [Core.ReturnNode(nothing)]
end
