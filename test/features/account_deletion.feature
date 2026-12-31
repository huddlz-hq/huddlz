@async @database @conn @account_deletion
Feature: People delete their own account
  As a person who no longer wants to use huddlz
  I want to delete my account from the app
  So that my details are gone while the groups I was part of keep their history

  Background:
    Given the following users exist:
      | email                 | role | display_name |
      | leave801@example.com  | user | Lee Leaving  |
      | owner801@example.com  | user | Owner Olive  |
      | member801@example.com | user | Member Maya  |
    And the user "leave801@example.com" has password "Password123!"
    And a public group "Deletion Book Club" exists with owner "owner801@example.com"
    And "leave801@example.com" is a member of "Deletion Book Club"
    And "member801@example.com" is a member of "Deletion Book Club"

  Scenario: Deleting an account ends access everywhere
    Given "leave801@example.com" is signed in to the app with password "Password123!"
    And "leave801@example.com" has an API key
    When "leave801@example.com" deletes their account in the app with password "Password123!"
    Then the account is deleted
    And the app is signed out of the deleted account
    And the API key of "leave801@example.com" is rejected
    And nobody can sign in to the app as "leave801@example.com" with password "Password123!"
    And the deleted account keeps no personal details

  Scenario: Deleting an account gives up group memberships and upcoming spots
    Given the huddl "Next Chapter" exists in group "Deletion Book Club" hosted by "owner801@example.com"
    And "Next Chapter" has room for 2 people
    And "leave801@example.com" has RSVPed to "Next Chapter"
    And "member801@example.com" is on the waitlist for "Next Chapter"
    And "leave801@example.com" is signed in to the app with password "Password123!"
    When "leave801@example.com" deletes their account in the app with password "Password123!"
    Then the account is deleted
    And the deleted account is no longer a member of "Deletion Book Club"
    And the deleted account is no longer attending "Next Chapter"
    And "member801@example.com" is confirmed for "Next Chapter"
    And "member801@example.com" has one notification about getting a spot at "Next Chapter"

  Scenario: Shared history keeps a neutral name
    Given the past huddl "Last Chapter" exists in group "Deletion Book Club" hosted by "owner801@example.com"
    And "leave801@example.com" attended "Last Chapter"
    And "member801@example.com" attended "Last Chapter"
    And "leave801@example.com" is signed in to the app with password "Password123!"
    When "leave801@example.com" deletes their account in the app with password "Password123!"
    And I am signed in as "member801@example.com"
    And I visit the huddl page for "Last Chapter"
    Then I should see "Deleted member"
    And I should not see "Lee Leaving"

  Scenario: What the person wrote in a chat goes with their account
    Given the huddl "Next Chapter" exists in group "Deletion Book Club" hosted by "owner801@example.com"
    And "leave801@example.com" has written "I'll bring my spare copy" in the chat of "Next Chapter"
    And "member801@example.com" has written "Can't wait" in the chat of "Next Chapter"
    And "leave801@example.com" is signed in to the app with password "Password123!"
    When "leave801@example.com" deletes their account in the app with password "Password123!"
    And I am signed in as "member801@example.com"
    And I visit the huddl "Next Chapter"
    Then the message "Can't wait" is in the chat
    But the message "I'll bring my spare copy" is not in the chat

  Scenario: Groups the person owns are archived and their upcoming huddlz cancelled
    Given a public group "Deletion Garden Club" exists with owner "leave801@example.com"
    And "member801@example.com" is a member of "Deletion Garden Club"
    And the huddl "Spring Planting" exists in group "Deletion Garden Club" hosted by "leave801@example.com"
    And "member801@example.com" has RSVPed to "Spring Planting"
    And "leave801@example.com" is signed in to the app with password "Password123!"
    When "leave801@example.com" deletes their account in the app with password "Password123!"
    Then the account is deleted
    And the group "Deletion Garden Club" is archived
    And the huddl "Spring Planting" is cancelled
    And the group "Deletion Book Club" is not archived

  Scenario: Everyone going is told the huddl is off, whether or not they joined the group
    Given a public group "Deletion Garden Club" exists with owner "leave801@example.com"
    And the huddl "Spring Planting" exists in group "Deletion Garden Club" hosted by "leave801@example.com"
    And "member801@example.com" has RSVPed to "Spring Planting"
    And "leave801@example.com" is signed in to the app with password "Password123!"
    When "leave801@example.com" deletes their account in the app with password "Password123!"
    Then the group "Deletion Garden Club" is archived
    And "member801@example.com" is told that "Spring Planting" was cancelled because "The organizer closed their huddlz account."
    And that email sends them to all huddlz and not to the closed group

  Scenario: The wrong password keeps the account
    Given "leave801@example.com" is signed in to the app with password "Password123!"
    When "leave801@example.com" deletes their account in the app with password "NotMyPassword1!"
    Then the account deletion is refused with "That password isn't right."
    And the app is still signed in as "Lee Leaving"

  Scenario: The email address can be used again after deletion
    Given "leave801@example.com" is signed in to the app with password "Password123!"
    When "leave801@example.com" deletes their account in the app with password "Password123!"
    Then someone can register in the app as "leave801@example.com"

  Scenario: Missing password refuses account deletion
    Given "leave801@example.com" is signed in to the app with password "Password123!"
    When "leave801@example.com" tries to delete their account in the app without a password
    Then the account deletion is refused with "Enter your password to delete your account."
    And the app is still signed in as "Lee Leaving"

  Scenario: Deleting an account clears invitations, notifications, drafts, and admin role
    Given "leave801@example.com" is an admin
    And a public group "Deletion Draft Club" exists with owner "leave801@example.com"
    And a draft huddl "Secret Draft" exists in group "Deletion Draft Club" hosted by "leave801@example.com"
    And a private group "Invite Only Club" exists with owner "owner801@example.com"
    And "owner801@example.com" invited "leave801@example.com" to "Invite Only Club"
    And "member801@example.com" has a notification naming "leave801@example.com"
    And "leave801@example.com" has a notification
    And "leave801@example.com" is signed in to the app with password "Password123!"
    When "leave801@example.com" deletes their account in the app with password "Password123!"
    Then the account is deleted
    And the deleted account has role "user"
    And no invitation exists for "leave801@example.com"
    And the draft huddl "Secret Draft" no longer exists
    And the deleted account has no notifications
    And notifications for "member801@example.com" show "Deleted member" instead of "Lee Leaving"

  Scenario: Deleting an account removes drafts inside groups that were already archived
    Given a public group "Old Archived Club" exists with owner "leave801@example.com"
    And the past huddl "Old Gathering" exists in group "Old Archived Club" hosted by "leave801@example.com"
    And a draft huddl "Forgotten Draft" exists in group "Old Archived Club" hosted by "leave801@example.com"
    And "leave801@example.com" archived the group "Old Archived Club"
    And "leave801@example.com" is signed in to the app with password "Password123!"
    When "leave801@example.com" deletes their account in the app with password "Password123!"
    Then the account is deleted
    And the draft huddl "Forgotten Draft" no longer exists
    And the huddl "Old Gathering" still exists
