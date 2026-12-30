@async @database @conn @rules_check_agreement
Feature: Agreeing to have words checked
  As someone who writes to other people on huddlz
  I want to decide whether an AI reads my words first
  So that nothing I write goes to another company without my say

  Background:
    Given the following users exist:
      | email             | display_name |
      | olive@example.com | Olive Owner  |

  Scenario: Nobody has agreed until they say so
    Given I am signed in as "olive@example.com"
    When I visit "/profile"
    Then "Let an AI read my messages before they're sent" is off
    And I'm told who reads my words and what they keep

  Scenario: Turning the check on and off again
    Given I am signed in as "olive@example.com"
    When I visit "/profile"
    And I turn on "Let an AI read my messages before they're sent"
    Then the page confirms the change was saved
    When I visit "/profile"
    Then "Let an AI read my messages before they're sent" is on
    When I turn off "Let an AI read my messages before they're sent"
    Then "Let an AI read my messages before they're sent" is off

  Scenario: Deleting an account ends the agreement
    Given the user "olive@example.com" has password "Password123!"
    And "olive@example.com" has agreed to have their words checked
    And "olive@example.com" is signed in to the app with password "Password123!"
    When "olive@example.com" deletes their account in the app with password "Password123!"
    Then they no longer agree to have their words checked
