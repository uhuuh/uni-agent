"""Runtime compatibility patches for Ascend training."""


def defer_fsdp2_optimizer_load():
    from functools import wraps

    from verl.workers.engine.fsdp.utils.fsdp_utils import load_fsdp_optimizer, offload_fsdp_optimizer
    from verl.workers.engine.fsdp.transformer_impl import EngineTrainModeCtx, FSDPEngine

    original_switch = EngineTrainModeCtx._context_switch
    original_step = FSDPEngine.optimizer_step

    @wraps(original_switch)
    def context_switch(self, device):
        engine = self.engine
        if (
            device == "npu"
            and not self.disable_auto_offload
            and engine.engine_config.strategy == "fsdp2"
            and engine.is_optimizer_offload_enabled
        ):
            offload_params = engine.is_param_offload_enabled
            if offload_params:
                engine.to(device=device, model=True, optimizer=False, grad=True)
            engine._officebench_defer_optimizer_load = True
        else:
            original_switch(self, device)
            if device == "cpu" and not self.disable_auto_offload:
                engine._officebench_defer_optimizer_load = False

    @wraps(original_step)
    def optimizer_step(self):
        if not getattr(self, "_officebench_defer_optimizer_load", False):
            return original_step(self)

        try:
            load_fsdp_optimizer(self.optimizer, "npu")
            return original_step(self)
        finally:
            offload_fsdp_optimizer(self.optimizer)

    EngineTrainModeCtx._context_switch = context_switch
    FSDPEngine.optimizer_step = optimizer_step


defer_fsdp2_optimizer_load()
