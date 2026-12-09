; Whole aggregates as SSA values, written the way a front end other than
; clang's C one (Rust, Swift, a hand-written pass) would: insertvalue and
; extractvalue chains, nested structs and arrays, an i128 field, select and
; freeze of a whole struct, and structs passed to and returned from
; functions by value. 48_aggregates.c calls the scalar-only entry points.
; No target triple: the same file is the native reference's, too.

%Pt = type { i32, i16 }
%Rec = type { i8, %Pt, [3 x i32], double, { i64, float } }

define { i32, i32 } @agg_divmod(i32 %a, i32 %b) {
  %q = sdiv i32 %a, %b
  %r = srem i32 %a, %b
  %v0 = insertvalue { i32, i32 } undef, i32 %q, 0
  %v1 = insertvalue { i32, i32 } %v0, i32 %r, 1
  ret { i32, i32 } %v1
}

define i32 @agg_use_divmod(i32 %a, i32 %b) {
  %d = call { i32, i32 } @agg_divmod(i32 %a, i32 %b)
  %q = extractvalue { i32, i32 } %d, 0
  %r = extractvalue { i32, i32 } %d, 1
  %t = mul i32 %q, 1000
  %s = add i32 %t, %r
  ret i32 %s
}

define void @agg_rec_build(ptr %out, i32 %k) {
  %k8 = trunc i32 %k to i8
  %r0 = insertvalue %Rec zeroinitializer, i8 %k8, 0
  %x = mul i32 %k, 7
  %r1 = insertvalue %Rec %r0, i32 %x, 1, 0
  %y = trunc i32 %k to i16
  %y2 = sub i16 0, %y
  %r2 = insertvalue %Rec %r1, i16 %y2, 1, 1
  %arr0 = insertvalue [3 x i32] undef, i32 %k, 0
  %k2 = add i32 %k, 100
  %arr1 = insertvalue [3 x i32] %arr0, i32 %k2, 1
  %arr2 = insertvalue [3 x i32] %arr1, i32 -5, 2
  %r3 = insertvalue %Rec %r2, [3 x i32] %arr2, 2
  %kd = sitofp i32 %k to double
  %half = fmul double %kd, 0.5
  %r4 = insertvalue %Rec %r3, double %half, 3
  %k64 = sext i32 %k to i64
  %big = mul i64 %k64, 1000000007
  %r5 = insertvalue %Rec %r4, i64 %big, 4, 0
  %r6 = insertvalue %Rec %r5, float 2.5, 4, 1
  %r7 = freeze %Rec %r6
  store %Rec %r7, ptr %out
  ret void
}

define i64 @agg_rec_sum(ptr %p) {
  %r = load %Rec, ptr %p
  %tag = extractvalue %Rec %r, 0
  %pt = extractvalue %Rec %r, 1
  %px = extractvalue %Pt %pt, 0
  %py = extractvalue %Pt %pt, 1
  %arr = extractvalue %Rec %r, 2
  %a1 = extractvalue [3 x i32] %arr, 1
  %a2 = extractvalue %Rec %r, 2, 2
  %inner = extractvalue %Rec %r, 4
  %big = extractvalue { i64, float } %inner, 0
  %t64 = sext i8 %tag to i64
  %x64 = sext i32 %px to i64
  %y64 = sext i16 %py to i64
  %b1 = sext i32 %a1 to i64
  %b2 = sext i32 %a2 to i64
  %s1 = add i64 %t64, %x64
  %s2 = add i64 %s1, %y64
  %s3 = add i64 %s2, %b1
  %s4 = add i64 %s3, %b2
  %s5 = add i64 %s4, %big
  ret i64 %s5
}

define i32 @agg_takes(%Pt %p, [3 x i32] %arr, i32 %k) {
  %x = extractvalue %Pt %p, 0
  %y = extractvalue %Pt %p, 1
  %y32 = sext i16 %y to i32
  %a0 = extractvalue [3 x i32] %arr, 0
  %a2 = extractvalue [3 x i32] %arr, 2
  %t1 = mul i32 %x, %k
  %t2 = add i32 %t1, %y32
  %t3 = sub i32 %t2, %a0
  %t4 = add i32 %t3, %a2
  ret i32 %t4
}

define %Pt @agg_swap(%Pt %p) {
  %x = extractvalue %Pt %p, 0
  %y = extractvalue %Pt %p, 1
  %x16 = trunc i32 %x to i16
  %y32 = sext i16 %y to i32
  %q0 = insertvalue %Pt %p, i32 %y32, 0
  %q1 = insertvalue %Pt %q0, i16 %x16, 1
  ret %Pt %q1
}

define i32 @agg_pick(i32 %c, ptr %a, ptr %b) {
  %va = load %Pt, ptr %a
  %vb = load %Pt, ptr %b
  %cc = icmp ne i32 %c, 0
  %v = select i1 %cc, %Pt %va, %Pt %vb
  %w = call %Pt @agg_swap(%Pt %v)
  %rec = load %Rec, ptr %a
  %arr = extractvalue %Rec %rec, 2
  %t = call i32 @agg_takes(%Pt %w, [3 x i32] %arr, i32 %c)
  ret i32 %t
}

define void @agg_wide(ptr %out, i64 %x) {
  %w = sext i64 %x to i128
  %w2 = mul i128 %w, 18446744073709551616
  %w3 = add i128 %w2, 12345
  %v0 = insertvalue { i128, i8 } undef, i128 %w3, 0
  %v1 = insertvalue { i128, i8 } %v0, i8 77, 1
  store { i128, i8 } %v1, ptr %out
  %back = load { i128, i8 }, ptr %out
  %hi = extractvalue { i128, i8 } %back, 0
  %neg = sub i128 0, %hi
  %v2 = insertvalue { i128, i8 } %back, i128 %neg, 0
  store { i128, i8 } %v2, ptr %out
  ret void
}
