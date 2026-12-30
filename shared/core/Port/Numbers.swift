#if os(Android)
import Android

// 安卓的 Foundation 只给 Double 的三角函数，规则里大多用 Float，补上这几个。

func sin(_ x: Float) -> Float { sinf(x) }
func cos(_ x: Float) -> Float { cosf(x) }
func tan(_ x: Float) -> Float { tanf(x) }
func asin(_ x: Float) -> Float { asinf(x) }
func acos(_ x: Float) -> Float { acosf(x) }
func atan(_ x: Float) -> Float { atanf(x) }
func atan2(_ y: Float, _ x: Float) -> Float { atan2f(y, x) }
func exp(_ x: Float) -> Float { expf(x) }
func log(_ x: Float) -> Float { logf(x) }
func pow(_ x: Float, _ y: Float) -> Float { powf(x, y) }
func hypot(_ x: Float, _ y: Float) -> Float { hypotf(x, y) }
func fmod(_ x: Float, _ y: Float) -> Float { fmodf(x, y) }
#endif
