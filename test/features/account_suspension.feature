@async @database @conn @account_suspension
Feature: Administrators suspend abusive accounts and restore mistaken suspensions
  As an administrator
  I want to suspend an abusive account with a reason
  So that the person loses access and exposure while the community keeps its records

  Background:
    Given the following users exist:
      | email                 | role  | display_name       |
      | admin587@example.com  | admin | Admin Alex         |
      | other587@example.com  | admin | Admin Avery        |
      | owner587@example.com  | user  | Owner Olive        |
      | spam587@example.com   | user  | Crypto Kings Promo |
      | member587@example.com | user  | Member Maya        |
    And a public group "Suspension Portland Elixir" exists with owner "owner587@example.com"
    And "spam587@example.com" is an organizer of "Suspension Portland Elixir"
    And "member587@example.com" is an organizer of "Suspension Portland Elixir"

  Scenario: An administrator suspends an account with a reason
    Given I am signed in as "admin587@example.com"
    When I visit "/admin/users"
    Then "Crypto Kings Promo" is listed under "People"
    And the menu for "Crypto Kings Promo" offers "Suspend account"
    When I choose "Suspend account" from the menu for "Crypto Kings Promo"
    And I confirm with "Suspend account"
    Then I should see "Say why"
    And "spam587@example.com" is not suspended
    When I fill in "Reason" with "Repeated coin listings"
    And I confirm with "Suspend account"
    Then I should see "Crypto Kings Promo is suspended"
    And "Crypto Kings Promo" is not listed among the accounts
    And the suspension of "spam587@example.com" records "admin587@example.com" and the reason "Repeated coin listings"
    When I click "Suspended"
    Then "Crypto Kings Promo" is listed under "Suspended"
    And I should see "Repeated coin listings"
    And I should see "by Admin Alex"

  Scenario: Only administrators can suspend or restore
    Given I am signed in as "owner587@example.com"
    When I try to suspend "spam587@example.com" through the API
    Then the suspension is refused
    And "spam587@example.com" is not suspended
    When "admin587@example.com" suspends "spam587@example.com" for "Spam"
    And I try to restore "spam587@example.com" through the API
    Then the restoration is refused
    And "spam587@example.com" is suspended

  Scenario: Suspension ends the person's access everywhere at once
    Given the user "spam587@example.com" has password "Password123!"
    And "spam587@example.com" is signed in on another device
    And "spam587@example.com" has an API key
    When "admin587@example.com" suspends "spam587@example.com" for "Spam"
    Then the other device is signed out with "This account is suspended"
    And the API key of "spam587@example.com" is rejected
    And "spam587@example.com" cannot sign in with password "Password123!"
    But the public group page for "Suspension Portland Elixir" is still open to browse

  @suspension_socket
  Scenario: Suspension ends access on an already connected API client
    Given "spam587@example.com" has an open authenticated API connection
    When "admin587@example.com" suspends "spam587@example.com" for "Spam"
    Then the open API connection can no longer read the person's account

  Scenario: A password reset does not lift a suspension
    Given the user "spam587@example.com" has password "Password123!"
    And "admin587@example.com" suspends "spam587@example.com" for "Spam"
    When "spam587@example.com" resets their password to "NewPassword456!"
    Then I should see "This account is suspended"
    And I should not be signed in
    And "spam587@example.com" cannot sign in with password "NewPassword456!"

  Scenario: Confirming an email address does not lift a suspension
    Given "spam587@example.com" has not confirmed their address
    And "spam587@example.com" asks for the confirmation email again
    And "admin587@example.com" suspends "spam587@example.com" for "Spam"
    When I visit "/"
    And I open the confirmation link sent to "spam587@example.com"
    Then the page tells me the link no longer works and offers to sign in
    And I should not be signed in
    And "spam587@example.com" is still unconfirmed

  Scenario: A suspended person cannot finish an email change they had started
    Given the user "spam587@example.com" has password "Password123!"
    And "spam587@example.com" has asked to change their email to "elsewhere587@example.com"
    And I approve the email change from "spam587@example.com"
    And I open the email-change link sent to "elsewhere587@example.com"
    When "admin587@example.com" suspends "spam587@example.com" for "Spam"
    And I click "Approve email change"
    Then I should see "This approval could not be completed."
    And "spam587@example.com" is suspended

  Scenario: An email change started before a suspension does not survive it
    Given the user "spam587@example.com" has password "Password123!"
    And "spam587@example.com" has asked to change their email to "elsewhere587@example.com"
    And I approve the email change from "spam587@example.com"
    And "admin587@example.com" suspends "spam587@example.com" for "Spam"
    When "admin587@example.com" restores "spam587@example.com"
    And I open the email-change link sent to "elsewhere587@example.com"
    Then I should see "This approval link is invalid, expired, or already used."

  Scenario Outline: A suspended person cannot come back through the same inbox
    Given the following users exist:
      | email       | role | display_name |
      | <suspended> | user | Coin Kings   |
    And "admin587@example.com" suspends "<suspended>" for "Spam"
    When I sign up as "<other spelling>"
    And I open the confirmation link sent to "<other spelling>"
    And I click "Confirm my email"
    Then I should see "This email address can't be used on huddlz."
    And "<other spelling>" is still unconfirmed

    Examples:
      | suspended               | other spelling                 |
      | coins587@example.com    | coins587+again@example.com     |
      | coins587+a@example.com  | Coins587@example.com           |
      | coin.kings587@gmail.com | co.inkings587+2@googlemail.com |

  Scenario: A password reset is no way around a suspended inbox either
    Given "admin587@example.com" suspends "spam587@example.com" for "Spam"
    And I sign up as "spam587+again@example.com"
    When "spam587+again@example.com" resets their password to "NewPassword456!"
    Then I should see "This email address can't be used on huddlz."
    And "spam587+again@example.com" is still unconfirmed

  Scenario: Another account cannot move to a suspended person's inbox
    Given the user "member587@example.com" has password "Password123!"
    And "admin587@example.com" suspends "spam587@example.com" for "Spam"
    And "member587@example.com" has asked to change their email to "spam587+new@example.com"
    And I approve the email change from "member587@example.com"
    When I open the email-change link sent to "spam587+new@example.com"
    And I click "Approve email change"
    Then I should see "This email address can't be used on huddlz."

  Scenario: Signing up tells nobody that an inbox belongs to a suspended person
    Given "admin587@example.com" suspends "spam587@example.com" for "Spam"
    When I sign up as "spam587+curious@example.com"
    Then I should be signed in

  Scenario: Suspending one person leaves everyone else free to join
    Given "admin587@example.com" suspends "spam587@example.com" for "Spam"
    When I sign up as "member587+second@example.com"
    And I open the confirmation link sent to "member587+second@example.com"
    And I click "Confirm my email"
    Then "member587+second@example.com" is confirmed

  Scenario: An address its account never confirmed bars nobody from the inbox
    Given "spam587@example.com" has not confirmed their address
    And "admin587@example.com" suspends "spam587@example.com" for "Spam"
    When I sign up as "spam587+owner@example.com"
    And I open the confirmation link sent to "spam587+owner@example.com"
    And I click "Confirm my email"
    Then "spam587+owner@example.com" is confirmed

  Scenario: Restoring a suspended person frees their inbox
    Given "admin587@example.com" suspends "spam587@example.com" for "Spam"
    And I sign up as "spam587+again@example.com"
    When "admin587@example.com" restores "spam587@example.com"
    And I open the confirmation link sent to "spam587+again@example.com"
    And I click "Confirm my email"
    Then "spam587+again@example.com" is confirmed

  Scenario: A suspended account disappears from member lists and who's going
    Given the huddl "Elixir Hack Night" exists in group "Suspension Portland Elixir" hosted by "owner587@example.com"
    And "spam587@example.com" has RSVPed to "Elixir Hack Night"
    And "member587@example.com" has RSVPed to "Elixir Hack Night"
    And "admin587@example.com" suspends "spam587@example.com" for "Spam"
    Given I am signed in as "owner587@example.com"
    When I open the organizer roster for "Suspension Portland Elixir"
    Then I should see "2 people"
    And I should not see "Crypto Kings Promo"
    When I visit the group page for "Suspension Portland Elixir"
    Then I should not see "Crypto Kings Promo"
    Given I am signed in as "member587@example.com"
    When I visit the huddl page for "Elixir Hack Night"
    Then I should see "Member Maya"
    And I should not see "Crypto Kings Promo"
    And the API members of "Suspension Portland Elixir" do not include "Crypto Kings Promo"
    And the API people going to "Elixir Hack Night" do not include "Crypto Kings Promo"

  Scenario: Records that must keep their author show a neutral label
    Given the past huddl "Coin Listing Party" exists in group "Suspension Portland Elixir" hosted by "spam587@example.com"
    And "spam587@example.com" attended "Coin Listing Party"
    And "member587@example.com" attended "Coin Listing Party"
    When "admin587@example.com" suspends "spam587@example.com" for "Spam"
    Given I am signed in as "member587@example.com"
    When I visit the huddl page for "Coin Listing Party"
    Then I should see "Suspended account"
    And I should not see "Crypto Kings Promo"
    And the people going to "Coin Listing Party" read through the API include "Suspended account" but not "Crypto Kings Promo"
    Given I am signed in as "owner587@example.com"
    When I visit "/organize/suspension-portland-elixir"
    Then the feed shows "Suspended account RSVPd to Coin Listing Party"
    And the feed does not show "Crypto Kings Promo RSVPd to Coin Listing Party"

  Scenario: Suspension releases upcoming spots and lets the waitlist move
    Given the huddl "Full House" exists in group "Suspension Portland Elixir" hosted by "spam587@example.com"
    And "Full House" has room for 1 people
    And "member587@example.com" is on the waitlist for "Full House"
    When "admin587@example.com" suspends "spam587@example.com" for "Spam"
    Then "member587@example.com" is confirmed for "Full House"
    And "member587@example.com" has one notification about getting a spot at "Full House"
    And "spam587@example.com" is no longer attending "Full House"
    And the RSVP by "spam587@example.com" to "Full House" is still on record

  Scenario: A suspended person on a waitlist is never promoted
    Given the huddl "Tight Squeeze" exists in group "Suspension Portland Elixir" hosted by "member587@example.com"
    And "Tight Squeeze" has room for 1 people
    And "spam587@example.com" is on the waitlist for "Tight Squeeze"
    And "owner587@example.com" is on the waitlist for "Tight Squeeze"
    When "admin587@example.com" suspends "spam587@example.com" for "Spam"
    And "member587@example.com" cancels the RSVP to "Tight Squeeze"
    Then "owner587@example.com" is confirmed for "Tight Squeeze"
    And "spam587@example.com" is no longer attending "Tight Squeeze"

  @suspension_huddl_review
  Scenario: Owned groups and upcoming huddlz stay and are flagged for review
    Given a public group "Crypto Kings PDX" exists with owner "spam587@example.com"
    And the huddl "Coin Launch" exists in group "Crypto Kings PDX" hosted by "spam587@example.com"
    And the huddl "Guest Coin Talk" exists in group "Suspension Portland Elixir" hosted by "spam587@example.com"
    When "admin587@example.com" suspends "spam587@example.com" for "Spam"
    Given I am signed in as "admin587@example.com"
    When I visit "/admin/users"
    And I click "Suspended"
    And I click "Review"
    Then I should see "Crypto Kings PDX"
    And I should see "Needs a look"
    And I should see "Coin Launch"
    And I should see "Guest Coin Talk"
    When I visit the group page for "Crypto Kings PDX"
    Then I should see "Coin Launch"
    And I should not see "Group settings"

  @suspension_private_review
  Scenario: Account review respects private group permissions
    Given a private group "Quiet Circle" exists with owner "spam587@example.com"
    And the huddl "Private Conversation" exists in group "Quiet Circle" hosted by "spam587@example.com"
    And "admin587@example.com" suspends "spam587@example.com" for "Spam"
    And I am signed in as "admin587@example.com"
    When I visit "/admin/users?scope=suspended"
    And I click "Review"
    Then I should not see "Quiet Circle"
    And I should not see "Private Conversation"
    And I should see "Only groups you can normally access are shown."

  @suspension_private_review
  Scenario: Account review keeps the administrator's ordinary organizer access
    Given a private group "Quiet Circle" exists with owner "spam587@example.com"
    And "admin587@example.com" is an organizer of "Quiet Circle"
    And the huddl "Private Conversation" exists in group "Quiet Circle" hosted by "spam587@example.com"
    And "admin587@example.com" suspends "spam587@example.com" for "Spam"
    And I am signed in as "admin587@example.com"
    When I visit "/admin/users?scope=suspended"
    And I click "Review"
    Then I should see "Quiet Circle"
    And I should see "Private Conversation"

  @suspension_notification_names
  Scenario: Pending email and the inbox hide a suspended person's old name
    Given the huddl "Elixir Hack Night" exists in group "Suspension Portland Elixir" hosted by "owner587@example.com"
    And "spam587@example.com" has RSVPed to "Elixir Hack Night"
    And I am signed in as "owner587@example.com"
    When I visit "/notifications"
    Then I should see "Crypto Kings Promo RSVPed to Elixir Hack Night"
    When "admin587@example.com" suspends "spam587@example.com" for "Spam"
    And pending notification email is delivered
    Then the RSVP email to "owner587@example.com" for "Elixir Hack Night" names "Suspended account" instead of "Crypto Kings Promo"
    When I visit "/notifications"
    Then I should see "Suspended account RSVPed to Elixir Hack Night"
    And I should not see "Crypto Kings Promo"

  @suspension_legacy_notification
  Scenario: Older notifications do not expose names that cannot be safely attributed
    Given an older RSVP notification names "Crypto Kings Promo" to "owner587@example.com" for "Elixir Hack Night"
    When "admin587@example.com" suspends "spam587@example.com" for "Spam"
    And pending notification email is delivered
    Then the RSVP email to "owner587@example.com" for "Elixir Hack Night" names "Someone" instead of "Crypto Kings Promo"
    Given I am signed in as "owner587@example.com"
    When I visit "/notifications"
    Then I should see "Someone RSVPed to Elixir Hack Night"
    And I should not see "Crypto Kings Promo"

  Scenario: The person gets one plain notice and no further community email
    When "admin587@example.com" suspends "spam587@example.com" for "Two member reports"
    Then a suspension notice is sent to "spam587@example.com" with the support address
    And the notice does not mention "Two member reports"
    When "owner587@example.com" announces the huddl "After the Fact" in "Suspension Portland Elixir"
    Then no huddl announcement is sent to "spam587@example.com"
    But a huddl announcement is sent to "member587@example.com"

  Scenario: Restoration is manual and brings back sign-in without reviving what was revoked
    Given the user "spam587@example.com" has password "Password123!"
    And "spam587@example.com" is signed in on another device
    And the huddl "Full House" exists in group "Suspension Portland Elixir" hosted by "spam587@example.com"
    And "Full House" has room for 1 people
    And "member587@example.com" is on the waitlist for "Full House"
    And "admin587@example.com" suspends "spam587@example.com" for "Mistaken report"
    And I am signed in as "admin587@example.com"
    When I visit "/admin/users"
    And I click "Suspended"
    And I choose "Restore account" from the menu for "Crypto Kings Promo"
    And I confirm with "Restore account"
    Then I should see "Crypto Kings Promo is restored"
    And "spam587@example.com" is not suspended
    When I click "Accounts"
    Then "Crypto Kings Promo" is listed under "People"
    And the other device is still signed out
    And "spam587@example.com" can sign in with password "Password123!"
    And "member587@example.com" is confirmed for "Full House"
    And "spam587@example.com" is no longer attending "Full House"

  Scenario: Administrators cannot suspend themselves or each other
    Given I am signed in as "admin587@example.com"
    When I visit "/admin/users"
    Then there is no menu for "Admin Alex"
    And the menu for "Admin Avery" does not offer "Suspend account"
