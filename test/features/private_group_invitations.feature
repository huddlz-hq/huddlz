@async @database @conn @launch_invitations
Feature: Private group invitations
  Organizers can invite people by email without exposing private groups.

  Background:
    Given the following users exist:
      | email                                         | role | display_name |
      | owner+private-group-invitations@example.com   | user | Group Owner  |
      | invitee+private-group-invitations@example.com | user | Invited User |
    And a private group "Quiet Makers" exists with owner "owner+private-group-invitations@example.com"

  Scenario: An invited person accepts and gains private group access
    Given I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for "invitee+private-group-invitations@example.com"
    Then I should see "Invitation sent to invitee+private-group-invitations@example.com."
    And an invitation email should be sent to "invitee+private-group-invitations@example.com" for "Quiet Makers"
    Given I am signed in as "invitee+private-group-invitations@example.com"
    When I try to visit the group page for "Quiet Makers"
    Then I should see the branded not found recovery page
    When I visit "/notifications"
    Then I should see "Inbox 1 unread"
    And I should see "Invites 1"
    When I click "Mark all as read"
    Then I should see "Inbox 0 unread"
    And I should see "Invites 1"
    When I visit "/notifications?filter=invites"
    Then I should see "Invitation to Quiet Makers"
    When I click "Open"
    Then I should see "Back to invitations"
    When I click "Accept invitation"
    Then I should see "Welcome to Quiet Makers."
    And I should see "You accepted this invitation."
    When I click "Back to invitations"
    Then I should see "Invites 0"
    And I should see "No pending invitations"
    When I visit "/groups"
    Then I should see "Quiet Makers"

  Scenario: A new recipient registers from their email and accepts the intended invitation
    Given I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for "new-maker@example.com"
    Then I should see "Invitation sent to new-maker@example.com."
    And an invitation email should be sent to "new-maker@example.com" for "Quiet Makers"
    When I follow that invitation email while signed out
    Then I should see "Sign in or join to see your invitation."
    When I click "Join huddlz"
    And I complete registration as "new-maker@example.com"
    And I confirm the registration email sent to "new-maker@example.com"
    Then I should see "Group invitation"
    And I should see "Quiet Makers"
    And I should see "Accept invitation"
    When I try to visit the group page for "Quiet Makers"
    Then I should see the branded not found recovery page
    When I reopen the invitation email
    And I click "Accept invitation"
    Then I should see "Welcome to Quiet Makers."
    When I click "Open group"
    Then I should see "Quiet Makers"

  Scenario: An invitation email does not give a different account private group access
    Given I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for "new-maker@example.com"
    Then an invitation email should be sent to "new-maker@example.com" for "Quiet Makers"
    When I follow that invitation email while signed out
    And I click "Join huddlz"
    And I complete registration as "different-maker@example.com"
    Then I should see "Sign in with the email address that received it"
    And I should not see "Accept invitation"
    When I try to visit the group page for "Quiet Makers"
    Then I should see the branded not found recovery page

  Scenario Outline: An organizer cannot send a duplicate pending email invitation
    Given I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for "<email>"
    Then I should see "Invitation sent to <email>."
    When I submit a member invitation for "<duplicate_email>"
    Then I should see "This person already has a pending invitation to this group."
    And I should not see "Could not send that invitation."
    And I should see "Awaiting response"

    Examples:
      | email                                         | duplicate_email                               |
      | new-maker@example.com                         | NEW-MAKER@example.com                         |
      | invitee+private-group-invitations@example.com | INVITEE+PRIVATE-GROUP-INVITATIONS@example.com |

  Scenario: An organizer is told when the person is already a member
    Given "invitee+private-group-invitations@example.com" is a member of "Quiet Makers"
    And I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for "invitee+private-group-invitations@example.com"
    Then I should see "Could not send that invitation. They may already be a member"
    And I should see "No invitations yet."

  Scenario: An organizer is told when the person is a member who has not confirmed their address
    Given "invitee+private-group-invitations@example.com" is a member of "Quiet Makers"
    And "invitee+private-group-invitations@example.com" has not confirmed their address
    And I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for "invitee+private-group-invitations@example.com"
    Then I should see "Could not send that invitation. They may already be a member"
    And I should see "No invitations yet."

  Scenario: An organizer is told what is wrong with the email they entered
    Given I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for ""
    Then I should see "Enter an email address."
    And I should not see "Could not send that invitation."
    When I submit a member invitation for "not an email"
    Then I should see "Enter a valid email address."
    And I should not see "Could not send that invitation."
    And I should see "No invitations yet."

  Scenario: A revoked email invitation cannot be claimed after registration
    Given I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for "new-maker@example.com"
    Then an invitation email should be sent to "new-maker@example.com" for "Quiet Makers"
    When I click "Revoke"
    Then I should see "Take back this invitation?"
    When I click "Yes, revoke it"
    Then I should see "Revoked"
    When I follow that invitation email while signed out
    And I click "Join huddlz"
    And I complete registration as "new-maker@example.com"
    Then I should see "That invitation isn't available."
    And I should not see "Accept invitation"
    When I try to visit the group page for "Quiet Makers"
    Then I should see the branded not found recovery page

  Scenario: A new recipient can decline without joining and revisit without duplicate notifications
    Given I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for "new-maker@example.com"
    Then an invitation email should be sent to "new-maker@example.com" for "Quiet Makers"
    When I follow that invitation email while signed out
    And I click "Join huddlz"
    And I complete registration as "new-maker@example.com"
    And I confirm the registration email sent to "new-maker@example.com"
    And I click "Decline"
    Then I should see "Invitation declined."
    When I reopen the invitation email
    Then I should see "You declined this invitation."
    When I visit "/notifications"
    Then I should see "Inbox 1 unread"
    And I should see "Invites 0"
    When I try to visit the group page for "Quiet Makers"
    Then I should see the branded not found recovery page

  Scenario: Expired invitations remain unavailable and can be replaced
    Given I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for "new-maker@example.com"
    Then an invitation email should be sent to "new-maker@example.com" for "Quiet Makers"
    Given the pending invitation to "new-maker@example.com" for "Quiet Makers" has expired
    When I open the member workspace for "Quiet Makers"
    Then I should see "Expired"
    When I submit a member invitation for "new-maker@example.com"
    Then I should see "Invitation sent to new-maker@example.com."
    And I should see "Awaiting response"
    When I follow that invitation email while signed out
    And I click "Join huddlz"
    And I complete registration as "new-maker@example.com"
    Then I should see "That invitation isn't available."
    And I should not see "Accept invitation"

  Scenario: Sharing a private group link does not grant access
    Given I am signed in as "owner+private-group-invitations@example.com"
    When I visit the group page for "Quiet Makers"
    Then "Quiet Makers" has working email and QR sharing controls
    When I open that shared group link while signed out
    Then I should see the branded not found recovery page
    Given I am signed in as "invitee+private-group-invitations@example.com"
    When I try to visit the group page for "Quiet Makers"
    Then I should see the branded not found recovery page

  Scenario: Registered recipients keep their invitation email preference
    Given I am signed in as "invitee+private-group-invitations@example.com"
    When I visit "/profile/notifications"
    And I turn off "I was invited to a group"
    Then the page confirms the change was saved
    Given I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for "invitee+private-group-invitations@example.com"
    Then no invitation email should be sent to "invitee+private-group-invitations@example.com"
    Given I am signed in as "invitee+private-group-invitations@example.com"
    When I visit "/notifications?filter=invites"
    Then I should see "Invitation to Quiet Makers"
    When I click "Open"
    And I click "Accept invitation"
    Then I should see "Welcome to Quiet Makers."

  Scenario: Invitations respect preferences chosen after independent registration
    Given I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for "new-maker@example.com"
    Then an invitation email should be sent to "new-maker@example.com" for "Quiet Makers"
    When I start registration without an invitation link
    And I complete registration as "new-maker@example.com"
    And I visit "/profile/notifications"
    And I turn off "I was invited to a group"
    Then the page confirms the change was saved

    When I confirm the registration email sent to "new-maker@example.com"
    And I visit "/notifications?filter=invites"
    Then I should see "Invitation to Quiet Makers"
    When I click "Open"
    And I click "Accept invitation"
    Then I should see "Welcome to Quiet Makers."
    And no invitation email should be sent to "new-maker@example.com"

  Scenario: Independently registered recipients confirm their email before the invitation reaches their account
    Given I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for "new-maker@example.com"
    Then an invitation email should be sent to "new-maker@example.com" for "Quiet Makers"
    When I start registration without an invitation link
    And I complete registration as "new-maker@example.com"
    And I visit "/notifications?filter=invites"
    Then I should see "No pending invitations"
    When I confirm the registration email sent to "new-maker@example.com"
    Then an invitation email should be sent to "new-maker@example.com" for "Quiet Makers"
    And that invitation email includes notification preferences and unsubscribe links
    When I visit "/notifications?filter=invites"
    Then I should see "Invitation to Quiet Makers"

  Scenario: An invitation waits until the account holding its address confirms it
    Given I start registration without an invitation link
    And I complete registration as "new-maker@example.com"
    And I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for "new-maker@example.com"
    Then I should see "Invitation sent to new-maker@example.com."
    And I should see "Awaiting response"
    And I should not see "New Maker"
    And an invitation email should be sent to "new-maker@example.com" for "Quiet Makers"
    When I return to the browser where I registered
    And I visit "/notifications"
    Then I should see "Inbox 0 unread"
    And I should see "Invites 0"
    When I visit "/notifications?filter=invites"
    Then I should see "No pending invitations"
    When I confirm the registration email sent to "new-maker@example.com"
    And I visit "/notifications?filter=invites"
    Then I should see "Invitation to Quiet Makers"
    When I click "Open"
    And I click "Accept invitation"
    Then I should see "Welcome to Quiet Makers."

  Scenario: An invitation opened from its email reaches the inbox once the address is confirmed
    Given I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for "new-maker@example.com"
    Then an invitation email should be sent to "new-maker@example.com" for "Quiet Makers"
    When I follow that invitation email while signed out
    And I click "Join huddlz"
    And I complete registration as "new-maker@example.com"
    Then I should see "Group invitation"
    And I should see "Quiet Makers"
    When I visit "/notifications"
    Then I should see "Inbox 0 unread"
    And I should not see "Quiet Makers"
    When I confirm the registration email sent to "new-maker@example.com"
    And I visit "/notifications"
    Then I should see "Inbox 1 unread"
    And I should see "Invitation to Quiet Makers"
    And no invitation email should be sent to "new-maker@example.com"

  Scenario: An address change keeps the stronger invitation to the same group
    Given the user "invitee+private-group-invitations@example.com" has password "OldPassword123!"
    And I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for "invitee+private-group-invitations@example.com"
    And I submit an organizer invitation for "replacement+maker@example.com"
    Then an invitation email should be sent to "replacement+maker@example.com" for "Quiet Makers"
    Given I am signed in as "invitee+private-group-invitations@example.com"
    When I visit "/profile"
    And I fill in "New email" with "replacement+maker@example.com"
    And I fill in "Confirm current password" with "OldPassword123!"
    And I click the "Change email" button
    And I approve the email change from "invitee+private-group-invitations@example.com"
    And I approve the email change from "replacement+maker@example.com"
    When I reopen the invitation email
    Then I should see "This invitation was combined with your other invitation to Quiet Makers."
    And I should see "Invitation to Quiet Makers"
    And no invitation email should be sent to "replacement+maker@example.com"
    When I visit "/notifications"
    Then I should see "Your invitation to Quiet Makers now offers the organizer role"
    When I visit "/notifications?filter=invites"
    Then I should see "Inbox 2 unread"
    And I should see "Invites 1"
    When I click "Open"
    Then I should see "Organizer invitation"
    When I click "Accept invitation"
    Then I should see "Welcome to Quiet Makers."
    Given I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    Then I should see "Combined with this person’s other invitation"

  Scenario: A person who already joined does not receive a redundant invitation on confirmation
    Given I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for "new-maker@example.com"
    Then an invitation email should be sent to "new-maker@example.com" for "Quiet Makers"
    When I start registration without an invitation link
    And I complete registration as "new-maker@example.com"
    Given "new-maker@example.com" is a member of "Quiet Makers"
    When I confirm the registration email sent to "new-maker@example.com"
    And I visit "/notifications?filter=invites"
    Then I should see "No pending invitations"
    When I visit "/notifications"
    Then I should not see "Invitation to Quiet Makers"
    And no invitation email should be sent to "new-maker@example.com"
    When I reopen the invitation email
    Then I should see "Already a group member"
    Given I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    Then I should see "Already a group member"

  Scenario: A current member can accept an invitation to become an organizer
    Given I am signed in as "owner+private-group-invitations@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit an organizer invitation for "new-maker@example.com"
    Then an invitation email should be sent to "new-maker@example.com" for "Quiet Makers"
    When I start registration without an invitation link
    And I complete registration as "new-maker@example.com"
    Given "new-maker@example.com" is a member of "Quiet Makers"
    When I confirm the registration email sent to "new-maker@example.com"
    And I visit "/notifications?filter=invites"
    And I click "Open"
    Then I should see "You’re already a member. Accept this invitation to become an organizer."
    When I click "Accept invitation"
    Then I should see "You’re now an organizer of Quiet Makers."
