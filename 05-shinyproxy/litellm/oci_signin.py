"""Sign LiteLLM's calls to OCI Generative AI with this pod's own identity.

LiteLLM's proxy can only be configured with a stored API key. Its Oracle code
also accepts a signer object from Oracle's SDK, so this hook, which LiteLLM runs
before every model call, hands it one. config.yaml names it under "callbacks".
"""

import asyncio

from litellm.integrations.custom_logger import CustomLogger
from oci.auth.signers import get_oke_workload_identity_resource_principal_signer


class PodSignIn(CustomLogger):
    signer = None

    def current_signer(self):
        if self.signer is None:
            self.signer = get_oke_workload_identity_resource_principal_signer()
        # Gets a new token if the last one is past half its life. The signer does
        # not do that by itself when LiteLLM uses it.
        self.signer.get_security_token()
        return self.signer

    async def async_pre_call_deployment_hook(self, kwargs, call_type):
        kwargs["oci_signer"] = await asyncio.to_thread(self.current_signer)
        return kwargs


sign_in = PodSignIn()
