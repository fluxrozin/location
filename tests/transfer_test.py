"""Offline tests using throwaway keys only, with no device or pairing files."""
import hashlib
import unittest
import uuid
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding, rsa, ed25519
from scripts.transfer import TransferError, recipient, wrap


class TransferTest(unittest.TestCase):
    def test_offline(self):
        private = rsa.generate_private_key(65537, 2048)
        der = private.public_key().public_bytes(serialization.Encoding.DER, serialization.PublicFormat.PKCS1)
        with self.assertRaises(TransferError):
            recipient(der, "invalid")
        key = recipient(der, hashlib.sha256(der).hexdigest()[:12])
        identity = ed25519.Ed25519PrivateKey.generate()
        record = dict(private_key=identity.private_bytes_raw(), public_key=identity.public_key().public_bytes_raw())
        host = str(uuid.uuid4()).upper()
        wrapped = wrap(key, record, host)
        self.assertEqual(len(wrapped), 256)
        data = private.decrypt(wrapped, padding.OAEP(padding.MGF1(hashes.SHA256()), hashes.SHA256(), None))
        self.assertEqual(data, record["private_key"] + host.encode())
        with self.assertRaises(TransferError):
            wrap(key, record, "invalid")
        with self.assertRaises(TransferError):
            wrap(key, dict(record, public_key=bytes(32)), host)
