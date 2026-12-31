import SwiftUI

/// Command Line Tools には SwiftUI の @ViewState マクロのプラグインがないため、
/// 型エイリアス経由でプロパティラッパーとして使う。
typealias ViewState = SwiftUI.State
