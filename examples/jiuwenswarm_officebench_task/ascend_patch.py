"""Runtime compatibility patch for the Ascend Triton driver."""


def apply_patch():
    from triton.backends import backends
    from verl.utils.kernel.linear_cross_entropy.triton import lce_asc

    def ensure_ascend_triton_driver():
        driver = lce_asc._triton_driver
        if driver is None:
            return
        if hasattr(driver, "_active"):
            if driver._active is not None:
                return
        elif driver.active is not driver.default:
            return
        try:
            ascend_backend = backends.get("ascend")
            if ascend_backend is not None and ascend_backend.driver.is_active():
                driver.set_active(ascend_backend.driver())
        except Exception:
            pass

    lce_asc._ensure_ascend_triton_driver = ensure_ascend_triton_driver


apply_patch()
