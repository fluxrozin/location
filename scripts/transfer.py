"""Transfer this USB device's existing RemotePairing identity to Location."""
import asyncio
import hashlib
import hmac
import logging
import sys
from uuid import UUID

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding, rsa, ed25519
from pymobiledevice3.lockdown import create_using_usbmux
from pymobiledevice3.remote.tunnel_service import RemotePairingLockdownService
from pymobiledevice3.services.house_arrest import HouseArrestService
from pymobiledevice3.services.installation_proxy import InstallationProxyService
from pymobiledevice3.usbmux import list_devices


class TransferError(Exception):
    """Messages in this class must never contain identifiers or credentials."""


class ExistingPair(RemotePairingLockdownService):
    # connect(autopair=False) can return normally even if verification failed.
    verified = False

    async def _validate_pairing(self):
        self.verified = await super()._validate_pairing()
        return self.verified


def recipient(der, code):
    expected = hashlib.sha256(der).hexdigest()[:12].upper()
    if not code.isascii() or not hmac.compare_digest(code.strip().upper(), expected):
        raise TransferError("照合コード不一致。転送しません。")
    key = serialization.load_der_public_key(der)
    if not isinstance(key, rsa.RSAPublicKey) or key.key_size != 2048:
        raise TransferError("取込鍵の形式が違います。")
    return key


def wrap(key, record, identifier):
    if len(identifier) != 36 or str(UUID(identifier)) != identifier.lower():
        raise TransferError("ホスト識別子の形式が違います。")
    secret = record["private_key"]
    signing = ed25519.Ed25519PrivateKey.from_private_bytes(secret)
    if signing.public_key().public_bytes_raw() != record["public_key"]:
        raise TransferError("ペアリング記録が一致しません。")
    return key.encrypt(secret + identifier.encode("ascii"), padding.OAEP(
        mgf=padding.MGF1(hashes.SHA256()), algorithm=hashes.SHA256(), label=None))


async def transfer(code):
    devices = [d for d in await list_devices() if d.connection_type == "USB"]
    if len(devices) != 1:
        raise TransferError("対象のiPhoneだけをUSB接続し、ロックを解除してください。")
    async with await create_using_usbmux(serial=devices[0].serial, autopair=False,
                                        connection_type="USB") as device:
        async with InstallationProxyService(device) as proxy:
            apps = await proxy.get_apps(application_type="User")
        # Sideloadly may rewrite the bundle identifier. Require the public key
        # fingerprint shown on the phone even if the original ID matches.
        ids = [bid for bid, app in apps.items()
               if "Location" in (app.get("CFBundleExecutable"), app.get("CFBundleDisplayName"),
                                 app.get("CFBundleName"))
               and app.get("CFBundleShortVersionString") in ("0.3.0", "0.3.1", "0.3.2", "0.4.0", "0.4.1", "0.5.0", "0.5.1", "0.5.2", "0.5.3", "0.6.0", "0.7.0", "0.8.0", "0.8.1", "0.8.2", "0.9.0", "1.0.0", "1.0.1")]
        if len(ids) != 1:
            raise TransferError("対応するLocationを1件に特定できません。署名と導入を確認してください。")
        files = await HouseArrestService.create(device, ids[0], documents_only=True)
        try:
            request = "/Documents/Location-request.der"
            reply = "/Documents/Location-response.bin"
            if not await files.exists(request):
                raise TransferError("アプリで「USB取込を準備」を押してください。")
            key = recipient(await files.get_file_contents(request), code)
            service = await ExistingPair.create(device)
            try:
                await service.connect(autopair=False)
                if not service.verified or not service.pair_record:
                    raise TransferError("この端末の既存ペアリングを確認できません。")
                encrypted = wrap(key, service.pair_record, service.identifier)
            finally:
                await service.close()
            await files.set_file_contents(reply, encrypted)
            if await files.get_file_contents(reply) != encrypted:
                raise TransferError("転送を確認できません。取込を中止して再試行してください。")
        finally:
            await files.close()


if __name__ == "__main__":
    logging.disable(logging.CRITICAL)
    try:
        code = input("本人のiPhoneで「USB取込を準備」を押し、12桁の照合コードを入力してください > ")
        asyncio.run(asyncio.wait_for(transfer(code), timeout=45))
        print("暗号化転送完了。アプリで「転送後に取込」を押してください。")
    except TransferError as error:
        sys.exit(str(error))
    except Exception as error:
        sys.exit("転送失敗 (" + type(error).__name__ + ")。USB接続とアプリの準備状態を確認してください。")
