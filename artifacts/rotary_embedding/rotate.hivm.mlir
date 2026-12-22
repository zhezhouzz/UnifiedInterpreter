// -----// IR Dump Before ConvertHIVMToStandard (convert-hivm-to-std) //----- //
module attributes {dlti.target_system_spec = #dlti.target_system_spec<"NPU" : #hacc.target_device_spec<#dlti.dl_entry<"AI_CORE_COUNT", 28 : i32>, #dlti.dl_entry<"CUBE_CORE_COUNT", 28 : i32>, #dlti.dl_entry<"VECTOR_CORE_COUNT", 56 : i32>, #dlti.dl_entry<"UB_SIZE", 2031616 : i32>, #dlti.dl_entry<"L1_SIZE", 4194304 : i32>, #dlti.dl_entry<"L0A_SIZE", 524288 : i32>, #dlti.dl_entry<"L0B_SIZE", 524288 : i32>, #dlti.dl_entry<"L0C_SIZE", 2097152 : i32>, #dlti.dl_entry<"UB_ALIGN_SIZE", 256 : i32>, #dlti.dl_entry<"L1_ALIGN_SIZE", 256 : i32>, #dlti.dl_entry<"L0C_ALIGN_SIZE", 4096 : i32>, #dlti.dl_entry<"MINIMAL_D_CACHE_SIZE", 262144 : i32>, #dlti.dl_entry<"MAXIMUM_D_CACHE_SIZE", 983040 : i32>, #dlti.dl_entry<"ARCH", "dav-c310">, #dlti.dl_entry<"UB_BANK_GROUP_COUNT", 16 : i32>>>, hacc.mode = "tla", hacc.target = #hacc.target<"Ascend950PR_9579">, hivm.module_core_type = #hivm.module_core_type<AIV>} {
  func.func @rotate_scope_0(%arg0: memref<4x128xf32, #hivm.address_space<ub>>, %arg1: memref<4x1x128xf32, #hivm.address_space<ub>>) attributes {hivm.func_core_type = #hivm.func_core_type<AIV>, hivm.tcore_type = #hivm.tcore_type<VECTOR>, hivm.vector_function, hivm.vf_mode = #hivm.vf_mode<SIMD>, no_inline, vector_mode = "vec"} {
    %c0 = arith.constant 0 : index
    %c64 = arith.constant 64 : index
    %c1 = arith.constant 1 : index
    %c2 = arith.constant 2 : index
    %c3 = arith.constant 3 : index
    %res = ave.hir.vload <NORM> %arg0[%c0, %c0] {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x128xf32, #hivm.address_space<ub>> into vector<64xf32>
    %res_0 = ave.hir.vload <NORM> %arg0[%c0, %c64] {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x128xf32, #hivm.address_space<ub>> into vector<64xf32>
    %res_1 = ave.hir.vload <NORM> %arg1[%c0, %c0, %c0] {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x1x128xf32, #hivm.address_space<ub>> into vector<64xf32>
    %res_2 = ave.hir.vload <NORM> %arg1[%c0, %c0, %c64] {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x1x128xf32, #hivm.address_space<ub>> into vector<64xf32>
    %0 = ave.hir.pge <ALL> : vector<64xi1>
    %1 = ave.hir.vneg %res_0, %0 : vector<64xf32>, vector<64xi1>
    %2 = ave.hir.vmul %res_2, %1, %0 : vector<64xf32>, vector<64xi1>
    %3 = ave.hir.vmula %2, %res_1, %res, %0 : vector<64xf32>, vector<64xi1>
    %4 = ave.hir.vmul %res_2, %res, %0 : vector<64xf32>, vector<64xi1>
    %5 = ave.hir.vmula %4, %res_1, %res_0, %0 : vector<64xf32>, vector<64xi1>
    ave.hir.masked_store <NORM_B32> %arg1[%c0, %c0, %c0], %0, %3 {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x1x128xf32, #hivm.address_space<ub>>, vector<64xi1>, vector<64xf32>
    ave.hir.masked_store <NORM_B32> %arg1[%c0, %c0, %c64], %0, %5 {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x1x128xf32, #hivm.address_space<ub>>, vector<64xi1>, vector<64xf32>
    %res_3 = ave.hir.vload <NORM> %arg0[%c1, %c0] {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x128xf32, #hivm.address_space<ub>> into vector<64xf32>
    %res_4 = ave.hir.vload <NORM> %arg0[%c1, %c64] {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x128xf32, #hivm.address_space<ub>> into vector<64xf32>
    %res_5 = ave.hir.vload <NORM> %arg1[%c1, %c0, %c0] {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x1x128xf32, #hivm.address_space<ub>> into vector<64xf32>
    %res_6 = ave.hir.vload <NORM> %arg1[%c1, %c0, %c64] {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x1x128xf32, #hivm.address_space<ub>> into vector<64xf32>
    %6 = ave.hir.vneg %res_4, %0 : vector<64xf32>, vector<64xi1>
    %7 = ave.hir.vmul %res_6, %6, %0 : vector<64xf32>, vector<64xi1>
    %8 = ave.hir.vmula %7, %res_5, %res_3, %0 : vector<64xf32>, vector<64xi1>
    %9 = ave.hir.vmul %res_6, %res_3, %0 : vector<64xf32>, vector<64xi1>
    %10 = ave.hir.vmula %9, %res_5, %res_4, %0 : vector<64xf32>, vector<64xi1>
    ave.hir.masked_store <NORM_B32> %arg1[%c1, %c0, %c0], %0, %8 {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x1x128xf32, #hivm.address_space<ub>>, vector<64xi1>, vector<64xf32>
    ave.hir.masked_store <NORM_B32> %arg1[%c1, %c0, %c64], %0, %10 {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x1x128xf32, #hivm.address_space<ub>>, vector<64xi1>, vector<64xf32>
    %res_7 = ave.hir.vload <NORM> %arg0[%c2, %c0] {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x128xf32, #hivm.address_space<ub>> into vector<64xf32>
    %res_8 = ave.hir.vload <NORM> %arg0[%c2, %c64] {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x128xf32, #hivm.address_space<ub>> into vector<64xf32>
    %res_9 = ave.hir.vload <NORM> %arg1[%c2, %c0, %c0] {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x1x128xf32, #hivm.address_space<ub>> into vector<64xf32>
    %res_10 = ave.hir.vload <NORM> %arg1[%c2, %c0, %c64] {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x1x128xf32, #hivm.address_space<ub>> into vector<64xf32>
    %11 = ave.hir.vneg %res_8, %0 : vector<64xf32>, vector<64xi1>
    %12 = ave.hir.vmul %res_10, %11, %0 : vector<64xf32>, vector<64xi1>
    %13 = ave.hir.vmula %12, %res_9, %res_7, %0 : vector<64xf32>, vector<64xi1>
    %14 = ave.hir.vmul %res_10, %res_7, %0 : vector<64xf32>, vector<64xi1>
    %15 = ave.hir.vmula %14, %res_9, %res_8, %0 : vector<64xf32>, vector<64xi1>
    ave.hir.masked_store <NORM_B32> %arg1[%c2, %c0, %c0], %0, %13 {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x1x128xf32, #hivm.address_space<ub>>, vector<64xi1>, vector<64xf32>
    ave.hir.masked_store <NORM_B32> %arg1[%c2, %c0, %c64], %0, %15 {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x1x128xf32, #hivm.address_space<ub>>, vector<64xi1>, vector<64xf32>
    %res_11 = ave.hir.vload <NORM> %arg0[%c3, %c0] {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x128xf32, #hivm.address_space<ub>> into vector<64xf32>
    %res_12 = ave.hir.vload <NORM> %arg0[%c3, %c64] {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x128xf32, #hivm.address_space<ub>> into vector<64xf32>
    %res_13 = ave.hir.vload <NORM> %arg1[%c3, %c0, %c0] {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x1x128xf32, #hivm.address_space<ub>> into vector<64xf32>
    %res_14 = ave.hir.vload <NORM> %arg1[%c3, %c0, %c64] {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x1x128xf32, #hivm.address_space<ub>> into vector<64xf32>
    %16 = ave.hir.vneg %res_12, %0 : vector<64xf32>, vector<64xi1>
    %17 = ave.hir.vmul %res_14, %16, %0 : vector<64xf32>, vector<64xi1>
    %18 = ave.hir.vmula %17, %res_13, %res_11, %0 : vector<64xf32>, vector<64xi1>
    %19 = ave.hir.vmul %res_14, %res_11, %0 : vector<64xf32>, vector<64xi1>
    %20 = ave.hir.vmula %19, %res_13, %res_12, %0 : vector<64xf32>, vector<64xi1>
    ave.hir.masked_store <NORM_B32> %arg1[%c3, %c0, %c0], %0, %18 {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x1x128xf32, #hivm.address_space<ub>>, vector<64xi1>, vector<64xf32>
    ave.hir.masked_store <NORM_B32> %arg1[%c3, %c0, %c64], %0, %20 {hivm.tcore_type = #hivm.tcore_type<VECTOR>} : memref<4x1x128xf32, #hivm.address_space<ub>>, vector<64xi1>, vector<64xf32>
    return
  }
  func.func @rotate(%arg0: memref<?xi8, #hivm.address_space<gm>> {hacc.arg_type = #hacc.arg_type<sync_block_lock>}, %arg1: memref<?xi8, #hivm.address_space<gm>> {hacc.arg_type = #hacc.arg_type<workspace>}, %arg2: memref<?xf32, #hivm.address_space<gm>>, %arg3: memref<?xf32, #hivm.address_space<gm>>, %arg4: memref<?xf32, #hivm.address_space<gm>>, %arg5: i32, %arg6: i32, %arg7: i32) attributes {SyncBlockLockArgIdx = 0 : i64, WorkspaceArgIdx = 1 : i64, func_dyn_memref_args = dense<[true, true, true, true, true, false, false, false]> : vector<8xi1>, hacc.entry, hacc.function_kind = #hacc.function_kind<DEVICE>, hivm.func_core_type = #hivm.func_core_type<AIV>, mix_mode = "aiv", parallel_mode = "simd"} {
    %c0_i64 = arith.constant 0 : i64
    %c2048_i64 = arith.constant 2048 : i64
    %c512_i64 = arith.constant 512 : i64
    %c0 = arith.constant 0 : index
    %c1_i32 = arith.constant 1 : i32
    %0 = hivm.hir.get_block_idx -> i64
    %1 = arith.trunci %0 : i64 to i32
    %2 = arith.remsi %1, %arg5 : i32
    %3 = hivm.hir.pointer_cast(%c2048_i64) : memref<4x1x128xf32, #hivm.address_space<ub>>
    %4 = hivm.hir.pointer_cast(%c0_i64) : memref<4x128xf32, #hivm.address_space<ub>>
    hivm.hir.set_flag[<PIPE_MTE3>, <PIPE_MTE2>, <EVENT_ID0>]
    scf.for %arg8 = %2 to %c1_i32 step %arg5  : i32 {
      %5 = arith.extsi %arg8 : i32 to i64
      %6 = arith.muli %5, %c512_i64 : i64
      %7 = arith.index_cast %6 : i64 to index
      %reinterpret_cast = memref.reinterpret_cast %arg2 to offset: [%7], sizes: [4, 1, 128], strides: [128, 128, 1] : memref<?xf32, #hivm.address_space<gm>> to memref<4x1x128xf32, strided<[128, 128, 1], offset: ?>, #hivm.address_space<gm>>
      hivm.hir.wait_flag[<PIPE_MTE3>, <PIPE_MTE2>, <EVENT_ID0>]
      hivm.hir.load ins(%reinterpret_cast : memref<4x1x128xf32, strided<[128, 128, 1], offset: ?>, #hivm.address_space<gm>>) outs(%3 : memref<4x1x128xf32, #hivm.address_space<ub>>) {hivm.tcore_type = #hivm.tcore_type<VECTOR>, markDCacheInvalidatePatternVisited = 0 : i32} eviction_policy = <EvictFirst>
      %reinterpret_cast_0 = memref.reinterpret_cast %arg3 to offset: [%c0], sizes: [4, 128], strides: [128, 1] : memref<?xf32, #hivm.address_space<gm>> to memref<4x128xf32, strided<[128, 1], offset: ?>, #hivm.address_space<gm>>
      hivm.hir.load ins(%reinterpret_cast_0 : memref<4x128xf32, strided<[128, 1], offset: ?>, #hivm.address_space<gm>>) outs(%4 : memref<4x128xf32, #hivm.address_space<ub>>) {hivm.tcore_type = #hivm.tcore_type<VECTOR>, markDCacheInvalidatePatternVisited = 0 : i32} eviction_policy = <EvictFirst>
      hivm.hir.set_flag[<PIPE_MTE2>, <PIPE_V>, <EVENT_ID0>]
      hivm.hir.wait_flag[<PIPE_MTE2>, <PIPE_V>, <EVENT_ID0>]
      func.call @rotate_scope_0(%4, %3) {hivm.vector_function} : (memref<4x128xf32, #hivm.address_space<ub>>, memref<4x1x128xf32, #hivm.address_space<ub>>) -> ()
      hivm.hir.set_flag[<PIPE_V>, <PIPE_MTE3>, <EVENT_ID0>]
      %reinterpret_cast_1 = memref.reinterpret_cast %arg4 to offset: [%7], sizes: [4, 1, 128], strides: [128, 128, 1] : memref<?xf32, #hivm.address_space<gm>> to memref<4x1x128xf32, strided<[128, 128, 1], offset: ?>, #hivm.address_space<gm>>
      hivm.hir.wait_flag[<PIPE_V>, <PIPE_MTE3>, <EVENT_ID0>]
      hivm.hir.store ins(%3 : memref<4x1x128xf32, #hivm.address_space<ub>>) outs(%reinterpret_cast_1 : memref<4x1x128xf32, strided<[128, 128, 1], offset: ?>, #hivm.address_space<gm>>) {hivm.tcore_type = #hivm.tcore_type<VECTOR>}
      hivm.hir.set_flag[<PIPE_MTE3>, <PIPE_MTE2>, <EVENT_ID0>]
    }
    hivm.hir.wait_flag[<PIPE_MTE3>, <PIPE_MTE2>, <EVENT_ID0>]
    hivm.hir.pipe_barrier[<PIPE_ALL>]
    return
  }
}


