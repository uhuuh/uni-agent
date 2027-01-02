"""Ascend compatibility setup for OfficeBench Ray workers."""

from importlib.util import find_spec
from pathlib import Path
from runpy import run_path


def prepare_megatron_worker() -> None:
    """Run the image's NVRx fix before Ray deserializes Megatron objects."""
    adapter = find_spec("megatron_adaptor")
    if adapter is None or adapter.origin is None:
        raise ModuleNotFoundError("The Ascend image must provide megatron_adaptor")

    # Importing the package itself would initialize Ascend before Ray assigns a device.
    helper = Path(adapter.origin).parent / "patches" / "megatron" / "nvrx_compat.py"
    run_path(str(helper))["patch_nvrx_version_attr"]()
