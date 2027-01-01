@async @database @conn @live_editing
Feature: I hear when the huddl I am editing is changed by someone else
  As an organizer with a huddl's edit form open
  I want to know that someone else changed the huddl meanwhile
  So that we do not undo each other's work without noticing

  Background:
    Given the following users exist:
      | email                     | role | display_name   |
      | owner-edit@example.com    | user | Owner Olive    |
      | omar-edit@example.com     | user | Organizer Omar |
      | maya-edit@example.com     | user | Member Maya    |
    And a public group "Editing Hikers" exists with owner "owner-edit@example.com"
    And "omar-edit@example.com" is an organizer of "Editing Hikers"
    And "maya-edit@example.com" is a member of "Editing Hikers"
    And the owner publishes "Ridge walk" in "Editing Hikers"
    And I am signed in as "omar-edit@example.com"
    And I visit the edit page for huddl "Ridge walk"

  Scenario: I am told, and what I typed stays
    When I start a huddl called "Sunrise ridge walk"
    And the owner changes the description of "Ridge walk" to "Bring a headlamp"
    Then the page I have open says "This huddl was changed while you had it open"
    And the huddl I am writing is still called "Sunrise ridge walk"

  Scenario: Saving keeps a detail only the other person changed
    When I start a huddl called "Sunrise ridge walk"
    And the owner changes the description of "Ridge walk" to "Bring a headlamp"
    And I click the "Save changes" button
    Then I should see "Sunrise ridge walk"
    And I should see "Bring a headlamp"

  Scenario: I can start over with the latest
    When I start a huddl called "Sunrise ridge walk"
    And the owner changes the description of "Ridge walk" to "Bring a headlamp"
    And I click "Show the latest and start over"
    Then the description I am editing is "Bring a headlamp"
    And the huddl I am writing is still called "Ridge walk"
    And I should not see "This huddl was changed while you had it open"

  Scenario: Someone joining is no reason to tell me
    When "maya-edit@example.com" RSVPs to "Ridge walk" in another session
    Then I should not see "This huddl was changed while you had it open"

  Scenario: I am told when the draft I am editing is published
    Given the draft huddl "Canyon walk" exists in group "Editing Hikers"
    And I edit the draft "Canyon walk"
    And I should see "This is a draft, so only organizers can see it."
    When the owner publishes the draft "Canyon walk"
    Then the page I have open says "This huddl was changed while you had it open"
    And I should not see "This is a draft, so only organizers can see it."
