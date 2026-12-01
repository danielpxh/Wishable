#!/usr/bin/env pwsh
# Verifies the PocketBase API rules behind shared lists and reservations.
#
# The rules in pocketbase/pb_migrations/*_created_sharing.js are the security
# boundary for sharing, so they are tested against a real server rather than
# assumed. Each check below is one allow/deny case of the design in
# .kiro/specs/sharing/design.md.
#
# Usage (against a THROWAWAY server; it creates users and records):
#   ./scripts/verify-sharing-rules.ps1 -BaseUrl http://127.0.0.1:8099
#
# The server must run with this repo's pb_migrations and pb_hooks, e.g.
#   pocketbase serve --http=127.0.0.1:8099 --dir=<temp> \
#     --migrationsDir=pocketbase/pb_migrations --hooksDir=pocketbase/pb_hooks
#
# Exits 0 when every check passes, 1 otherwise.

param(
    [string]$BaseUrl = 'http://127.0.0.1:8099'
)

$ErrorActionPreference = 'Stop'
$script:failures = 0
$script:passes = 0

function Invoke-Pb {
    param(
        [string]$Method,
        [string]$Path,
        [object]$Body = $null,
        [hashtable]$Headers = @{}
    )
    $req = @{
        Uri             = "$BaseUrl$Path"
        Method          = $Method
        Headers         = $Headers
        UseBasicParsing = $true
        ContentType     = 'application/json'
    }
    if ($null -ne $Body) { $req.Body = ($Body | ConvertTo-Json -Depth 5 -Compress) }
    try {
        $r = Invoke-WebRequest @req
        $json = if ($r.Content) { $r.Content | ConvertFrom-Json } else { $null }
        return [pscustomobject]@{ Status = [int]$r.StatusCode; Json = $json; Raw = $r.Content }
    } catch {
        $resp = $_.Exception.Response
        if ($null -eq $resp) { throw }
        $status = [int]$resp.StatusCode
        # Windows PowerShell 5.1 has already consumed the response stream; the
        # body survives in ErrorDetails. PowerShell 7 leaves the stream readable.
        $raw = if ($_.ErrorDetails -and $_.ErrorDetails.Message) { $_.ErrorDetails.Message } else { '' }
        if (-not $raw) {
            try {
                $reader = New-Object System.IO.StreamReader($resp.GetResponseStream())
                $raw = $reader.ReadToEnd()
            } catch {}
        }
        $json = $null
        if ($raw) { try { $json = $raw | ConvertFrom-Json } catch {} }
        return [pscustomobject]@{ Status = $status; Json = $json; Raw = $raw }
    }
}

function Check {
    param([string]$Name, [bool]$Condition, [string]$Detail = '')
    if ($Condition) {
        $script:passes++
        Write-Host "  PASS  $Name" -ForegroundColor Green
    } else {
        $script:failures++
        Write-Host "  FAIL  $Name  $Detail" -ForegroundColor Red
    }
}

function New-User {
    param([string]$Email)
    $password = 'verify-sharing-' + [guid]::NewGuid().ToString('N').Substring(0, 12)
    $created = Invoke-Pb POST '/api/collections/users/records' @{
        email = $Email; password = $password; passwordConfirm = $password
    }
    if ($created.Status -ne 200) { throw "could not create $Email ($($created.Status)): $($created.Raw)" }
    $auth = Invoke-Pb POST '/api/collections/users/auth-with-password' @{
        identity = $Email; password = $password
    }
    if ($auth.Status -ne 200) { throw "could not sign in $Email ($($auth.Status)): $($auth.Raw)" }
    return [pscustomobject]@{ Id = $auth.Json.record.id; Token = $auth.Json.token }
}

function New-Secret {
    $bytes = New-Object byte[] 32
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    return ([Convert]::ToBase64String($bytes)).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

$run = [guid]::NewGuid().ToString('N').Substring(0, 8)
Write-Host "Verifying sharing rules against $BaseUrl (run $run)" -ForegroundColor Cyan

$owner = New-User "owner-$run@example.com"
$other = New-User "other-$run@example.com"
$asOwner = @{ Authorization = $owner.Token }
$asOther = @{ Authorization = $other.Token }

Write-Host 'shares'
$forged = Invoke-Pb POST '/api/collections/shares/records' @{
    owner = $owner.Id; title = 'Forged'; token = 'AAAAAAAAAAAAAAAAAAAAAAAA'
} $asOwner
Check 'owner cannot choose the share token' ($forged.Status -eq 400) "got $($forged.Status)"

$spoof = Invoke-Pb POST '/api/collections/shares/records' @{
    owner = $owner.Id; title = 'Spoofed owner'
} $asOther
Check 'a user cannot create a share owned by someone else' ($spoof.Status -eq 400) "got $($spoof.Status)"

$share = Invoke-Pb POST '/api/collections/shares/records' @{
    owner = $owner.Id; title = 'Birthday'; categoryName = 'Buy'
} $asOwner
Check 'owner can create a share' ($share.Status -eq 200) "got $($share.Status): $($share.Raw)"
$shareId = $share.Json.id
$token = $share.Json.token
Check 'server generates a 24-char token' ($token -match '^[A-Za-z0-9]{24}$') "token '$token'"

$withToken = @{ 'X-Share-Token' = $token }
$wrongToken = @{ 'X-Share-Token' = 'ZZZZZZZZZZZZZZZZZZZZZZZZ' }

$anonList = Invoke-Pb GET '/api/collections/shares/records'
Check 'anonymous list without token sees no shares' ($anonList.Json.totalItems -eq 0) "saw $($anonList.Json.totalItems)"
$wrongList = Invoke-Pb GET '/api/collections/shares/records' -Headers $wrongToken
Check 'a wrong token sees no shares' ($wrongList.Json.totalItems -eq 0) "saw $($wrongList.Json.totalItems)"
$tokenList = Invoke-Pb GET '/api/collections/shares/records' -Headers $withToken
Check 'the right token sees exactly that share' (
    $tokenList.Json.totalItems -eq 1 -and $tokenList.Json.items[0].id -eq $shareId
) "saw $($tokenList.Json.totalItems)"
$otherList = Invoke-Pb GET '/api/collections/shares/records' -Headers $asOther
Check "another signed-in user cannot list the owner's shares" ($otherList.Json.totalItems -eq 0) "saw $($otherList.Json.totalItems)"

$rotate = Invoke-Pb PATCH "/api/collections/shares/records/$shareId" @{ token = 'BBBBBBBBBBBBBBBBBBBBBBBB' } $asOwner
Check 'token is immutable' ($rotate.Status -ne 200) "got $($rotate.Status)"
$hijack = Invoke-Pb PATCH "/api/collections/shares/records/$shareId" @{ title = 'Hijacked' } ($asOther + $withToken)
Check 'a token holder cannot edit the share' ($hijack.Status -eq 404) "got $($hijack.Status)"
$rename = Invoke-Pb PATCH "/api/collections/shares/records/$shareId" @{ title = 'Birthday 2026' } $asOwner
Check 'owner can rename the share' ($rename.Status -eq 200) "got $($rename.Status)"

Write-Host 'share_items'
$foreignItem = Invoke-Pb POST '/api/collections/share_items/records' @{
    share = $shareId; wishId = 'w-x'; title = 'Injected'
} ($asOther + $withToken)
Check "a visitor cannot add items to someone else's list" ($foreignItem.Status -eq 400) "got $($foreignItem.Status)"

$item1 = Invoke-Pb POST '/api/collections/share_items/records' @{
    share = $shareId; wishId = 'w-1'; title = 'Headphones'; priority = 'high'; status = 'active'; position = 0
} $asOwner
$item2 = Invoke-Pb POST '/api/collections/share_items/records' @{
    share = $shareId; wishId = 'w-2'; title = 'Book'; priority = 'low'; status = 'active'; position = 1
} $asOwner
Check 'owner can publish items' ($item1.Status -eq 200 -and $item2.Status -eq 200) "got $($item1.Status)/$($item2.Status)"
$item1Id = $item1.Json.id
$item2Id = $item2.Json.id

$dupe = Invoke-Pb POST '/api/collections/share_items/records' @{
    share = $shareId; wishId = 'w-1'; title = 'Headphones again'
} $asOwner
Check 'a Wish is published at most once per list' ($dupe.Status -eq 400) "got $($dupe.Status)"

$anonItems = Invoke-Pb GET '/api/collections/share_items/records'
Check 'anonymous without token sees no items' ($anonItems.Json.totalItems -eq 0) "saw $($anonItems.Json.totalItems)"
$tokenItems = Invoke-Pb GET '/api/collections/share_items/records' -Headers $withToken
Check 'the token sees the published items' ($tokenItems.Json.totalItems -eq 2) "saw $($tokenItems.Json.totalItems)"
$editItem = Invoke-Pb PATCH "/api/collections/share_items/records/$item1Id" @{ title = 'Vandalised' } $withToken
Check 'a token holder cannot edit items' ($editItem.Status -eq 404) "got $($editItem.Status)"

Write-Host 'claims'
$secret = New-Secret
$claim = Invoke-Pb POST '/api/collections/claims/records' @{
    item = $item1Id; claimerName = 'Ana'
} ($withToken + @{ 'X-Claim-Secret' = $secret })
Check 'an anonymous visitor can reserve an item' ($claim.Status -eq 200) "got $($claim.Status): $($claim.Raw)"
$claimId = $claim.Json.id
Check 'the claim secret is never returned' ($null -eq $claim.Json.secret) 'secret was in the response'

$race = Invoke-Pb POST '/api/collections/claims/records' @{
    item = $item1Id; claimerName = 'Ben'
} ($withToken + @{ 'X-Claim-Secret' = (New-Secret) })
Check 'a second reservation of the same item is rejected' ($race.Status -eq 400) "got $($race.Status)"
$uniqueCode = $race.Json.data.item.code
Check 'the rejection is reported as a uniqueness conflict' ($uniqueCode -eq 'validation_not_unique') "code '$uniqueCode'"

$noTokenClaim = Invoke-Pb POST '/api/collections/claims/records' @{
    item = $item2Id; claimerName = 'Eve'
} @{ 'X-Claim-Secret' = (New-Secret) }
Check 'reserving without the list token is rejected' ($noTokenClaim.Status -eq 400) "got $($noTokenClaim.Status)"

$visitorClaims = Invoke-Pb GET '/api/collections/claims/records' -Headers $withToken
Check 'visitors see who reserved what' (
    $visitorClaims.Json.totalItems -eq 1 -and $visitorClaims.Json.items[0].claimerName -eq 'Ana'
) "saw $($visitorClaims.Json.totalItems)"
Check 'listed claims never expose the secret' ($null -eq $visitorClaims.Json.items[0].secret) 'secret was listed'

$ownerClaims = Invoke-Pb GET '/api/collections/claims/records' -Headers ($asOwner + $withToken)
Check 'the owner cannot see reservations (surprise rule)' ($ownerClaims.Json.totalItems -eq 0) "saw $($ownerClaims.Json.totalItems)"
$ownerClaim = Invoke-Pb POST '/api/collections/claims/records' @{
    item = $item2Id; claimerName = 'Me'
} ($asOwner + $withToken + @{ 'X-Claim-Secret' = (New-Secret) })
Check 'the owner cannot reserve their own items' ($ownerClaim.Status -eq 400) "got $($ownerClaim.Status)"
$signedInVisitor = Invoke-Pb GET '/api/collections/claims/records' -Headers ($asOther + $withToken)
Check 'a signed-in visitor still sees reservations' ($signedInVisitor.Json.totalItems -eq 1) "saw $($signedInVisitor.Json.totalItems)"

$filterProbe = Invoke-Pb GET "/api/collections/claims/records?filter=$([uri]::EscapeDataString("secret='$secret'"))" -Headers $withToken
Check 'visitors cannot probe the hidden secret with a filter' ($filterProbe.Status -ne 200 -or $filterProbe.Json.totalItems -eq 0) "status $($filterProbe.Status), saw $($filterProbe.Json.totalItems)"

$editClaim = Invoke-Pb PATCH "/api/collections/claims/records/$claimId" @{ claimerName = 'Mallory' } $withToken
Check 'claims are immutable' ($editClaim.Status -eq 403 -or $editClaim.Status -eq 404) "got $($editClaim.Status)"

$forgedSecret = Invoke-Pb POST '/api/collections/claims/records' @{
    item = $item2Id; claimerName = 'Eve'; secret = (New-Secret)
} $withToken
Check 'a reservation needs the secret header, not a body field' ($forgedSecret.Status -eq 400) "got $($forgedSecret.Status)"

$noSecret = Invoke-Pb DELETE "/api/collections/claims/records/$claimId" -Headers $withToken
Check 'un-reserving without the secret is rejected' ($noSecret.Status -eq 404) "got $($noSecret.Status)"
$badSecret = Invoke-Pb DELETE "/api/collections/claims/records/$claimId" -Headers ($withToken + @{ 'X-Claim-Secret' = (New-Secret) })
Check 'un-reserving with a wrong secret is rejected' ($badSecret.Status -eq 404) "got $($badSecret.Status)"
$unclaim = Invoke-Pb DELETE "/api/collections/claims/records/$claimId" -Headers ($withToken + @{ 'X-Claim-Secret' = $secret })
Check 'the claimer can un-reserve with their secret' ($unclaim.Status -eq 204) "got $($unclaim.Status)"

$fulfil = Invoke-Pb PATCH "/api/collections/share_items/records/$item2Id" @{ status = 'completed' } $asOwner
Check 'owner can mark an item fulfilled' ($fulfil.Status -eq 200) "got $($fulfil.Status)"
$lateClaim = Invoke-Pb POST '/api/collections/claims/records' @{
    item = $item2Id; claimerName = 'Ana'
} ($withToken + @{ 'X-Claim-Secret' = (New-Secret) })
Check 'a fulfilled item cannot be reserved' ($lateClaim.Status -eq 400) "got $($lateClaim.Status)"

$reclaim = Invoke-Pb POST '/api/collections/claims/records' @{
    item = $item1Id; claimerName = 'Ben'
} ($withToken + @{ 'X-Claim-Secret' = (New-Secret) })
Check 'an un-reserved item can be reserved again' ($reclaim.Status -eq 200) "got $($reclaim.Status)"

Write-Host 'revoke'
$revoke = Invoke-Pb DELETE "/api/collections/shares/records/$shareId" -Headers $asOwner
Check 'owner can revoke the share' ($revoke.Status -eq 204) "got $($revoke.Status)"
$afterItems = Invoke-Pb GET '/api/collections/share_items/records' -Headers $withToken
Check 'revoking removes the published items' ($afterItems.Json.totalItems -eq 0) "saw $($afterItems.Json.totalItems)"
$afterClaims = Invoke-Pb GET '/api/collections/claims/records' -Headers $withToken
Check 'revoking removes the reservations' ($afterClaims.Json.totalItems -eq 0) "saw $($afterClaims.Json.totalItems)"

Write-Host ''
Write-Host "$script:passes passed, $script:failures failed" -ForegroundColor ($(if ($script:failures -eq 0) { 'Green' } else { 'Red' }))
exit ($(if ($script:failures -eq 0) { 0 } else { 1 }))
