import BackgroundAssets
import ExtensionFoundation
import StoreKit

/// All four manifests use onDemand. Apple's managed implementation handles the transfers.
@main
struct SceneDownloader: StoreDownloaderExtension {}
