package secure

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha256"
	"encoding/json"
	"fmt"
)

const defaultDevelopmentKey = "picabobook-dev-master-key"

// CredentialCodec encrypts and decrypts stored bank credentials.
type CredentialCodec struct {
	key []byte
}

func NewCredentialCodec(secret string) *CredentialCodec {
	if secret == "" {
		secret = defaultDevelopmentKey
	}

	sum := sha256.Sum256([]byte(secret))
	return &CredentialCodec{key: sum[:]}
}

func (c *CredentialCodec) EncryptJSON(value any) ([]byte, error) {
	plaintext, err := json.Marshal(value)
	if err != nil {
		return nil, fmt.Errorf("marshal credentials: %w", err)
	}

	block, err := aes.NewCipher(c.key)
	if err != nil {
		return nil, fmt.Errorf("new cipher: %w", err)
	}

	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, fmt.Errorf("new gcm: %w", err)
	}

	nonce := make([]byte, gcm.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		return nil, fmt.Errorf("read nonce: %w", err)
	}

	ciphertext := gcm.Seal(nil, nonce, plaintext, nil)
	return append(nonce, ciphertext...), nil
}

func (c *CredentialCodec) DecryptJSON(blob []byte, target any) error {
	block, err := aes.NewCipher(c.key)
	if err != nil {
		return fmt.Errorf("new cipher: %w", err)
	}

	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return fmt.Errorf("new gcm: %w", err)
	}

	if len(blob) < gcm.NonceSize() {
		return fmt.Errorf("ciphertext too short")
	}

	nonce := blob[:gcm.NonceSize()]
	ciphertext := blob[gcm.NonceSize():]
	plaintext, err := gcm.Open(nil, nonce, ciphertext, nil)
	if err != nil {
		return fmt.Errorf("decrypt credentials: %w", err)
	}

	if err := json.Unmarshal(plaintext, target); err != nil {
		return fmt.Errorf("unmarshal credentials: %w", err)
	}

	return nil
}
