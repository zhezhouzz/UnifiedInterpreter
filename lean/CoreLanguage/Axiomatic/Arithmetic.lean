import Std

namespace CoreTrace

/-- 单个数据元素的运算。地址、循环变量和指令编号各自使用原有的整数类型。 -/
structure Arithmetic (Scalar : Type) where
  neg : Scalar → Scalar
  add : Scalar → Scalar → Scalar
  sub : Scalar → Scalar → Scalar
  mul : Scalar → Scalar → Scalar
  div : Scalar → Scalar → Scalar

/-- 精确有理数运算，除法沿用 Lean 的 Rat 定义。 -/
def Arithmetic.rational : Arithmetic Rat where
  neg := (-·)
  add := (· + ·)
  sub := (· - ·)
  mul := (· * ·)
  div := (· / ·)

/-- 自然数的减法在零处截断，取负按 0 - x 计算，除法取整数商。 -/
def Arithmetic.natural : Arithmetic Nat where
  neg := (0 - ·)
  add := (· + ·)
  sub := (· - ·)
  mul := (· * ·)
  div := (· / ·)

end CoreTrace
