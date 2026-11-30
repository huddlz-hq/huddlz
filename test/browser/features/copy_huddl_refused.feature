@copy_refused_browser
Feature: A copy that can no longer be made
  As an organizer with a copy open
  I want the page to leave the copy behind once it can no longer be made
  So that nothing of the huddl stays in a form I am typing in

  Scenario: Typing on after the huddl is deleted leaves for an empty form
    Given I opened a copy of an online huddl as one of its group's organizers
    When that huddl is deleted
    And I type several characters into the title in quick succession
    Then I am told that huddl can no longer be copied
    And I am on the group's new huddl page without a copy
    And no field of the form holds anything from that huddl

  Scenario: Saving a draft as the copy is refused saves nothing
    Given I opened a copy of an online huddl as one of its group's organizers
    When that huddl is deleted
    And I change the title and save a draft before the page answers
    Then I am told that huddl can no longer be copied
    And the group has no draft
    And I am on the group's new huddl page without a copy
    And no field of the form holds anything from that huddl

  Scenario: Moving on to the description is not undone
    Given I opened a copy of an online huddl as one of its group's organizers
    When that huddl is deleted
    And I type into the title and press Tab
    Then I am told that huddl can no longer be copied
    And keyboard focus is not put in the title

  Scenario: Reconnecting after the huddl is deleted restores nothing
    Given I opened a copy of an online huddl as one of its group's organizers
    When I type one more character into the title
    And my browser loses its connection
    And that huddl is deleted
    And my browser reconnects
    Then the form is no longer a copy
    And no field of the form holds anything from that huddl

  Scenario: Reconnecting with the huddl still there keeps what I typed
    Given I opened a copy of an online huddl as one of its group's organizers
    When I type into the title and press Tab
    And my browser loses its connection
    And my browser reconnects
    Then the form is still a copy holding what I typed

  Scenario: Losing the organizer role sends me back to the group
    Given I opened a copy of an online huddl as one of its group's organizers
    When I lose my organizer role
    And I type one more character into the title
    Then I am told I cannot create huddlz for the group
