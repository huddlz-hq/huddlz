@async @database @conn @live_account
Feature: What I change in one tab shows in the others
  As someone with huddlz open in more than one tab
  I want each of them to know what I did in another
  So that no page shows me how things used to be

  Background:
    Given the following users exist:
      | email                  | role | display_name |
      | maya-tabs@example.com  | user | Maya Tabs    |
      | owner-tabs@example.com | user | Owner Olive  |
    And I am signed in as "maya-tabs@example.com"

  Scenario: My new name shows on every page
    Given I visit "/agenda"
    When I change my display name to "Maya Woods" in another tab
    Then the page I have open says "Maya Woods"

  Scenario: My new picture shows on every page
    Given I visit "/agenda"
    And I should see the navbar avatar with initials "MT"
    When the following profile pictures exist:
      | user_email            | storage_path                             |
      | maya-tabs@example.com | /uploads/profile_pictures/maya/maya.jpg  |
    Then I should see the navbar avatar with image

  Scenario: A name I am typing stays when something else about me changes
    Given I visit "/profile"
    When I start changing my display name to "Maya of the Hills"
    And I change my display name to "Maya Woods" in another tab
    Then the page I have open says "Maya Woods"
    And the display name I am changing is still "Maya of the Hills"

  Scenario: The group I have open lets me join once I confirm my address
    Given a public group "Tab Readers" exists with owner "owner-tabs@example.com"
    And "maya-tabs@example.com" has not confirmed their address
    And I visit "/groups/tab-readers"
    And I should see "Confirm your email before you join"
    When I follow the link in my confirmation email in another tab
    Then the page I have open no longer lists "Confirm your email"
    When I click "Join group"
    Then the page I have open says "2 members"

  Scenario: A name I am typing stays when I confirm my address
    Given "maya-tabs@example.com" has not confirmed their address
    And I visit "/profile"
    When I start changing my display name to "Maya of the Hills"
    And I follow the link in my confirmation email in another tab
    Then I am not told to confirm my address
    And the display name I am changing is still "Maya of the Hills"

  Scenario: An email I turn off is off everywhere
    Given I visit "/profile/notifications"
    And "Confirmation when I RSVP to a huddl" is on
    When I turn off "Confirmation when I RSVP to a huddl" in another tab
    Then "Confirmation when I RSVP to a huddl" is off

  Scenario: A reminder I add is there in every tab
    Given I visit "/profile/notifications"
    When I add a reminder "2 days" before a huddl in another tab
    Then the page I have open says "2 days before"

  Scenario: My API keys are listed as they come, are used and go
    Given I visit "/profile/api-keys"
    And I should see "No keys yet"
    When I have an API key named "Kitchen laptop"
    Then the page I have open says "Never used"
    When my key "Kitchen laptop" is used with the API
    Then the page I have open says "Used just now"
    When I revoke the key "Kitchen laptop" in another tab
    Then the page I have open says "No keys yet"

  Scenario: Places I save elsewhere are there to choose
    Given a public group "Tab Hikers" exists with owner "maya-tabs@example.com"
    And I have the saved locations of "Tab Hikers" open
    When "Tab Hikers" has the saved location "Trail Head" at "1 Forest Road, Austin, TX"
    Then the page I have open says "Trail Head"
    Given I have the new huddl form for "Tab Hikers" open
    When I look through the saved locations
    And "Tab Hikers" has the saved location "Back Room" at "2 Hidden Lane, Austin, TX"
    Then I can choose the saved location "Back Room"
    When the saved location "Back Room" is renamed to "Garden Room"
    Then the page I have open says "Garden Room"

  Scenario: A group I start elsewhere joins the ones I organize
    Given I visit "/organize"
    When "maya-tabs@example.com" starts the group "Tab Singers" in another session
    Then the page I have open says "Tab Singers"
    When the owner renames the group "Tab Singers" to "Tab Writers"
    Then the page I have open says "Tab Writers"
