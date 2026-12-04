"""Copy and validate the resource bundles used by the host's locked SwiftPM dependencies."""
import argparse
import pathlib
import shutil

REQUIRED_BUNDLES = (
    "GRDB_GRDB.bundle",
    "KeyboardShortcuts_KeyboardShortcuts.bundle",
    "LaunchAtLogin_LaunchAtLogin.bundle",
    # mlx-swift 的 Metal 着色器库（default.metallib）：缺失时首次构建 BERT
    # 编码器会因无法初始化 GPU 流直接 fatalError 启动崩溃。
    "mlx-swift_Cmlx.bundle",
)


def validate_resources(app):
    app = pathlib.Path(app).resolve()
    resources = app / "Contents/Resources"
    resolved = []
    for name in REQUIRED_BUNDLES:
        bundle = resources / name
        if not bundle.is_dir():
            raise ValueError("Missing required SwiftPM resource bundle: " + str(bundle))
        if not bundle.resolve().is_relative_to(app):
            raise ValueError("Resource bundle escapes the app: " + str(bundle))
        if not any((bundle / path).is_file() for path in ("Info.plist", "Contents/Info.plist")):
            raise ValueError("Missing resource bundle Info.plist: " + str(bundle))
        resolved.append(bundle.resolve())
    return resolved


def copy_resources(products, app):
    products = pathlib.Path(products)
    resources = pathlib.Path(app) / "Contents/Resources"
    # Validate the complete source set before changing the destination.
    for name in REQUIRED_BUNDLES:
        if not (products / name).is_dir():
            raise ValueError("Missing required SwiftPM build resource: " + str(products / name))
    resources.mkdir(parents=True, exist_ok=True)
    for name in REQUIRED_BUNDLES:
        destination = resources / name
        if destination.exists():
            shutil.rmtree(destination)
        shutil.copytree(products / name, destination)
    return validate_resources(app)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("products", type=pathlib.Path)
    parser.add_argument("app", type=pathlib.Path)
    arguments = parser.parse_args()
    for resource in copy_resources(arguments.products, arguments.app):
        print("Verified packaged resource: " + str(resource))
