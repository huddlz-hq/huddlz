@async @database @conn @live_inbox
Feature: Notifications and invitations keep up while they are open
  As someone with my notifications open
  I want new ones to appear and answered ones to go
  So that I never open something that is already settled

  Background:
    Given the following users exist:
      | email                     | role | display_name |
      | owner-inbox@example.com   | user | Owner Olive  |
      | member-inbox@example.com  | user | Member Maya  |
      | invitee-inbox@example.com | user | Invited Ida  |
    And a private group "Quiet Inbox Makers" exists with owner "owner-inbox@example.com"
    And "member-inbox@example.com" is a member of "Quiet Inbox Makers"

  Scenario: The inbox follows what I am told, and what I read somewhere else
    Given the owner publishes "Sunrise hike" in "Quiet Inbox Makers"
    And "member-inbox@example.com" RSVPs to "Sunrise hike" in another session
    And I am signed in as "member-inbox@example.com"
    When I visit "/notifications"
    And the owner cancels "Sunrise hike"
    Then the page I have open says "Cancelled: Sunrise hike"
    When "member-inbox@example.com" marks everything as read in another session
    Then the page I have open says "0 unread"
    And I should not see "Mark all as read"

  Scenario: My invitations come and go as organizers send and revoke them
    Given I am signed in as "invitee-inbox@example.com"
    When I visit "/notifications?filter=invites"
    Then I should see "No pending invitations"
    When the owner invites "invitee-inbox@example.com" to "Quiet Inbox Makers"
    Then the page I have open says "Invitation to Quiet Inbox Makers"
    When the owner revokes the invitation of "invitee-inbox@example.com" to "Quiet Inbox Makers"
    Then the page I have open says "No pending invitations"

  Scenario: An invitation revoked while I read it can no longer be accepted
    Given the owner invites "invitee-inbox@example.com" to "Quiet Inbox Makers"
    And I am signed in as "invitee-inbox@example.com"
    When I open my invitation to "Quiet Inbox Makers"
    Then I should see "Accept invitation"
    When the owner revokes the invitation of "invitee-inbox@example.com" to "Quiet Inbox Makers"
    Then the page I have open says "The organizer revoked this invitation"
    And I should not see "Accept invitation"

  Scenario: An invitation waits while its group is archived
    Given the owner invites "invitee-inbox@example.com" to "Quiet Inbox Makers"
    And I am signed in as "invitee-inbox@example.com"
    When I open my invitation to "Quiet Inbox Makers"
    And the owner archives the group "Quiet Inbox Makers"
    Then the page I have open says "This group is archived"
    And I should not see "Accept invitation"

  Scenario: An organizer sees an invitation answered
    Given the owner invites "invitee-inbox@example.com" to "Quiet Inbox Makers"
    And I am signed in as "owner-inbox@example.com"
    When I open the member workspace for "Quiet Inbox Makers"
    Then I should see "Awaiting response"
    When "invitee-inbox@example.com" declines the invitation to "Quiet Inbox Makers"
    Then the page I have open says "Declined"

  Scenario: An invitation answered while I am about to take it back is no longer mine to take back
    Given the owner invites "invitee-inbox@example.com" to "Quiet Inbox Makers"
    And I am signed in as "owner-inbox@example.com"
    When I open the member workspace for "Quiet Inbox Makers"
    And I click "Revoke"
    Then I should see "Take back this invitation?"
    When "invitee-inbox@example.com" declines the invitation to "Quiet Inbox Makers"
    Then the page I have open no longer lists "Take back this invitation?"
    And I should see "Declined"
