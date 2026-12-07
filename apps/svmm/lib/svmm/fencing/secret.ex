defmodule Svmm.Fencing.Secret do
  @moduledoc """
  Encrypts the password of a host's management controller (BMC) before it is stored.

  AES-256-GCM (OTP `:crypto`, no extra dependency) with a key derived from the
  `secret_key_base`. The result is `v1.<iv>.<tag>.<ciphertext>` in URL-safe base64. Changing the
  `secret_key_base` makes stored passwords unreadable: they have to be entered again.

  Passwords never go in the topology or in a VM's XML: the topology is exported, the BMC password
  can power off every VM of a host.
  """

  @aad "svmm-fencing-v1"

  @doc "Encrypts a password."
  @spec encrypt(String.t()) :: String.t()
  def encrypt(plain) when is_binary(plain) do
    iv = :crypto.strong_rand_bytes(12)
    {cipher, tag} = :crypto.crypto_one_time_aead(:aes_256_gcm, key(), iv, plain, @aad, true)
    Enum.join(["v1" | Enum.map([iv, tag, cipher], &Base.url_encode64(&1, padding: false))], ".")
  end

  @doc "Decrypts what `encrypt/1` made; `:error` for anything else or another key."
  @spec decrypt(term()) :: {:ok, String.t()} | :error
  def decrypt("v1." <> rest) do
    with [iv, tag, cipher] <- String.split(rest, "."),
         {:ok, iv} <- Base.url_decode64(iv, padding: false),
         {:ok, tag} <- Base.url_decode64(tag, padding: false),
         {:ok, cipher} <- Base.url_decode64(cipher, padding: false),
         plain when is_binary(plain) <-
           :crypto.crypto_one_time_aead(:aes_256_gcm, key(), iv, cipher, @aad, tag, false) do
      {:ok, plain}
    else
      _ -> :error
    end
  end

  def decrypt(_other), do: :error

  defp key do
    secret =
      Application.get_env(:svmm, :secret_key_base) ||
        raise "config :svmm, :secret_key_base is not set"

    :crypto.hash(:sha256, "svmm-fencing:" <> secret)
  end
end
