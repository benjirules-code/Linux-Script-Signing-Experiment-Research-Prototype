#!/bin/bash

#---------------------------------------------------------------------------------
#Name: Codesinging.sh
#version: 1.6
#Author: Tony Carruthers
#---------------------------------------------------------------------------------

# Credentials file (stores username and hashed password)
CREDENTIALS_FILE="credentials.txt"

# Function to set immutable attribute to the script
make_script_immutable() {
  sudo chattr +i "$SCRIPT_TO_SIGN"
}

# Function to remove immutable attribute from the script
remove_script_immutable() {
  sudo chattr -i "$SCRIPT_TO_SIGN"
}

# Function to hash the script for integrity check
hash_script() {
  sha256sum "$SCRIPT_TO_SIGN" | awk '{print $1}'
}

# Function to authenticate user
authenticate_user() {
  if [[ ! -f $CREDENTIALS_FILE ]]; then
    echo "Error: Credentials not set up. Please run the script with '--setup' to set credentials."
    exit 1
  fi

  read -p "Username: " username
  read -s -p "Password: " password
  echo

  hashed_password=$(echo -n "$password" | sha256sum | awk '{print $1}')
  
  stored_credentials=$(cat $CREDENTIALS_FILE)
  stored_username=$(echo $stored_credentials | cut -d':' -f1)
  stored_hashed_password=$(echo $stored_credentials | cut -d':' -f2)

  if [[ "$username" == "$stored_username" && "$hashed_password" == "$stored_hashed_password" ]]; then
    echo "Authentication successful!"
  else
    echo "Error: Invalid username or password."
    exit 1
  fi
}

# Handle setup mode for setting credentials
if [[ "$1" == "--setup" ]]; then
  echo "Setting up credentials..."
  
  # Prompt the user to set new credentials
  read -p "Enter new username: " new_username
  read -s -p "Enter new password: " new_password
  echo
  read -s -p "Confirm new password: " confirm_password
  echo
  
  if [[ "$new_password" != "$confirm_password" ]]; then
    echo "Error: Passwords do not match. Exiting."
    exit 1
  fi
  
  # Hash the password
  hashed_new_password=$(echo -n "$new_password" | sha256sum | awk '{print $1}')
  
  # Store the new credentials in the file
  echo "$new_username:$hashed_new_password" > "$CREDENTIALS_FILE"
  echo "Credentials have been set successfully."
  
  exit 0
fi

# Check if script is run with sudo (deny execution)
if [[ "$EUID" -eq 0 ]]; then
  echo "Error: This script cannot be run with sudo."
  exit 1
fi

# Authenticate user before proceeding with signing
authenticate_user

# Prompt the user for the script to sign
read -p "Enter the script to sign: " SCRIPT_TO_SIGN

if [[ ! -f $SCRIPT_TO_SIGN ]]; then
  echo "Error: File '$SCRIPT_TO_SIGN' not found!"
  exit 1
fi

# Ensure write permissions by removing immutable attribute (if needed)
remove_script_immutable

# Check for existing signature
if grep -q "-----BEGIN PGP SIGNATURE-----" "$SCRIPT_TO_SIGN"; then
  echo "Warning: The script '$SCRIPT_TO_SIGN' is already signed."
  read -p "Do you want to re-sign it? (y/n): " response
  if [[ "$response" != "y" ]]; then
    echo "Exiting without re-signing."
    make_script_immutable
    exit 1
  fi
  # Remove old signature block
  sed -i '/# ---- Timestamp:/,/-----END PGP SIGNATURE-----/d' "$SCRIPT_TO_SIGN"
  echo "Old signature removed."
fi

# GPG key to use (same logic as before)
GPG_KEY=$(gpg --list-secret-keys --with-colons | grep '^sec' | head -n 1 | cut -d: -f5)

if [[ -z "$GPG_KEY" ]]; then
  echo "Error: No GPG key found!"
  exit 1
fi

TIMESTAMP=$(date "+%Y-%m-%d %H:%M:%S")
DEVICE_NAME=$(hostname)
AUTH_CODE=$(echo -n "${TIMESTAMP}${DEVICE_NAME}${SCRIPT_TO_SIGN}" | sha256sum | awk '{print $1}')

LOG_FILE="signing_log.txt"

# Create a temporary copy of the script for signing
TEMP_SIGN_SCRIPT=$(mktemp)
cp "$SCRIPT_TO_SIGN" "$TEMP_SIGN_SCRIPT"

# Disable passphrase caching for the GPG agent for this session
export GPG_TTY=$(tty)
gpgconf --kill gpg-agent
gpg --yes --pinentry-mode loopback --default-key "$GPG_KEY" --clearsign --output "${TEMP_SIGN_SCRIPT}_signed" "$TEMP_SIGN_SCRIPT"

if [[ $? -ne 0 ]]; then
  echo "Error: GPG signing failed!"
  rm "$TEMP_SIGN_SCRIPT"
  make_script_immutable
  exit 1
fi

# Append only the signature to the original script
gpg_signature=$(sed -n '/-----BEGIN PGP SIGNATURE-----/,$p' "${TEMP_SIGN_SCRIPT}_signed")

# Append timestamp, auth code, and signature to the script
{
  echo ""
  echo "# ---- Timestamp: $TIMESTAMP ----"
  echo "# ---- Auth Code: $AUTH_CODE ----"
  echo "$gpg_signature"
} >> "$SCRIPT_TO_SIGN"

# Clean up temp files
rm "$TEMP_SIGN_SCRIPT" "${TEMP_SIGN_SCRIPT}_signed"

# Recompute hash and store
SIGNED_SCRIPT_HASH=$(hash_script)
HASH_FILE="${SCRIPT_TO_SIGN}.hash"
echo "$SIGNED_SCRIPT_HASH" > "$HASH_FILE"

# Make the script immutable again
make_script_immutable

# Set permissions (read-only, execute for owner)
chmod 544 "$SCRIPT_TO_SIGN"

# Log the signing info
{
  echo "[$TIMESTAMP] Signed script: $SCRIPT_TO_SIGN"
  echo "Auth Code: $AUTH_CODE"
  echo "GPG Key: $GPG_KEY"
  echo "Device: $DEVICE_NAME"
  echo "-----------------------------"
} >> "$LOG_FILE"

# Success message
echo "Script '$SCRIPT_TO_SIGN' has been signed, re-signed, and made immutable."