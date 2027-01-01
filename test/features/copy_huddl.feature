@async @database @conn @copy_huddl
Feature: Copy a huddl
  As an organizer
  I want to start a new huddl from one my group already ran
  So that I can run the same gathering again without retyping it

  Scenario: Copying a past huddl from its page
    Given I organize a group with a past huddl "Hands-on with Ash Framework"
    When I visit that huddl and choose to copy it
    Then I see the new huddl form filled in from "Hands-on with Ash Framework"
    And the date suggested is the next matching weekday
    When I schedule the huddl
    Then the group has a new upcoming "Hands-on with Ash Framework"
    And the past huddl is unchanged

  Scenario: Scheduling a copy without the original's description or capacity limit
    Given I organize a group with a past huddl "Hands-on with Ash Framework"
    When I visit that huddl and choose to copy it
    And I clear the description and capacity limit
    And I schedule the huddl
    Then the new huddl has no description or capacity limit

  Scenario: Copying onto a time later than now in the huddl's time zone
    Given I organize a group with a past huddl "Hands-on with Ash Framework"
    When I visit that huddl and choose to copy it
    And I set it to start an hour from now
    And I schedule the huddl
    Then the group has a new huddl starting an hour from now

  Scenario: A copy doesn't put back a date or start time I cleared
    Given I organize a group with a past huddl "Hands-on with Ash Framework"
    When I visit that huddl and choose to copy it
    And I clear the date and start time
    And I schedule the huddl
    Then the "Date" field says "Date is required."
    And the "Start time" field says "Start time is required."
    And the group has no new huddl

  Scenario: Copying from the organizer list
    Given I organize a group with a past huddl "Hands-on with Ash Framework"
    When I copy it from the past huddlz on the organizer page
    Then I see the new huddl form filled in from "Hands-on with Ash Framework"

  Scenario: Copying an upcoming huddl
    Given I organize a group with an upcoming huddl "Elixir study night"
    When I visit that huddl and choose to copy it
    Then the date suggested is a week after that huddl

  Scenario: Leaving without saving creates nothing
    Given I organize a group with a past huddl "Hands-on with Ash Framework"
    When I visit that huddl and choose to copy it
    And I leave the form without saving
    Then the group has no new huddl

  Scenario: The cover comes along as a copy
    Given I organize a group with a past huddl "Hands-on with Ash Framework"
    And that huddl has a cover image
    When I visit that huddl and choose to copy it
    Then the form shows a copy of the original's cover
    When I schedule the huddl
    Then the new huddl has its own copy of the cover image
    When I remove the saved copy's cover
    Then the original cover is still available

  Scenario: Copying a huddl that shows the group's cover
    Given I organize a group with a past huddl "Hands-on with Ash Framework"
    And that huddl's group has a cover image
    When I visit that huddl and choose to copy it
    Then the form shows the group's cover
    When I schedule the huddl
    Then the new huddl shows the group's cover

  Scenario: Removing the copied cover
    Given I organize a group with a past huddl "Hands-on with Ash Framework"
    And that huddl has a cover image
    When I visit that huddl and choose to copy it
    And I remove the copied cover
    And I schedule the huddl
    Then the new huddl has no cover image
    And the original still has its cover image

  Scenario: The original's location was removed
    Given I organize a group with a past huddl "Hands-on with Ash Framework"
    And its location was removed from the address book
    When I visit that huddl and choose to copy it
    Then I am told the original's location was removed and to choose one

  Scenario: A copy of a series huddl starts as a one-off
    Given I organize a group with a weekly series "Elixir study night"
    When I visit that huddl and choose to copy it
    Then the new huddl form is not set to repeat
    And I am told the copy is a one-off from a weekly series

  Scenario: Members cannot copy
    Given a group I belong to as a member has a past huddl "Hands-on with Ash Framework"
    When I visit that huddl
    Then I cannot copy it

  Scenario: A copy link for another group's huddl opens an empty form
    Given I organize a group with a past huddl "Hands-on with Ash Framework"
    And I organize another group
    When I open the new huddl form for the other group copying that huddl
    Then the new huddl form is empty

  Scenario: The form copies only the huddl it was opened for
    Given another group has an upcoming online huddl "Remote pairing hour"
    And I organize a group of my own
    When my new huddl form is asked to copy that huddl
    Then nothing from that huddl appears in the form
    When that form is submitted as a copy of that huddl
    Then nothing from that huddl appears in the form
    And the group has no new huddl

  Scenario: A form opened without a copy never becomes one
    Given I organize a group with a past huddl "Hands-on with Ash Framework"
    And I organize another group
    When the new huddl form for the other group is asked to copy that huddl
    Then nothing from that huddl appears in the form

  Scenario: A form opened empty stays empty
    Given I organize a group with a past huddl "Hands-on with Ash Framework"
    When I open the new huddl form
    And the open form's address is changed to copy that huddl
    Then nothing from that huddl appears in the form

  Scenario: Losing the organizer role as a copy opens leaves an empty form
    Given a group I help organize has an upcoming online huddl "Remote pairing hour"
    When I lose my organizer role just as I open a copy of that huddl
    Then nothing from that huddl appears on the page

  Scenario: Losing the organizer role closes an open copy
    Given a group I help organize has an upcoming online huddl "Remote pairing hour"
    When I visit that huddl and choose to copy it
    Then I see the new huddl form filled in from "Remote pairing hour"
    When I lose my organizer role
    Then I am told I cannot create huddlz for the group

  Scenario: A copy cannot be scheduled after losing the organizer role
    Given a group I help organize has an upcoming online huddl "Remote pairing hour"
    When I visit that huddl and choose to copy it
    And my organizer role changes before the scheduling page hears about it
    And I schedule the huddl
    Then I am told I cannot create huddlz for the group
    And the group has no new huddl

  Scenario: A huddl deleted while its copy is open leaves an empty form
    Given a group I help organize has an upcoming online huddl "Remote pairing hour"
    When I visit that huddl and choose to copy it
    And that huddl is deleted
    And I change the copy's title
    Then I am told that huddl can no longer be copied
    And nothing from that huddl appears in the form

  Scenario: A copy of a deleted huddl cannot be scheduled
    Given a group I help organize has an upcoming online huddl "Remote pairing hour"
    When I visit that huddl and choose to copy it
    And that huddl is deleted
    And I schedule the huddl
    Then I am told that huddl can no longer be copied
    And nothing from that huddl appears in the form
    And the group has no new huddl

  Scenario: Losing the organizer role as a copy is saved sends me back to the group
    Given a group I help organize has an upcoming online huddl "Remote pairing hour"
    When I visit that huddl and choose to copy it
    And I lose my organizer role just as I schedule the huddl
    Then I am told I cannot create huddlz for the group
    And the group has no new huddl

  Scenario: What a copy's form held is not put back into a form without the copy
    Given a group I help organize has an upcoming online huddl "Remote pairing hour"
    When I open the new huddl form
    And my browser tries to put that huddl's copy back into it
    Then nothing from that huddl appears in the form

  Scenario: Copying a huddl with a 45-minute duration
    Given I organize a group with a 45-minute huddl
    When I visit that huddl and choose to copy it
    Then the copied duration is 45 minutes
    When I schedule the huddl
    Then the group has a new upcoming "Quick study session"

  Scenario: Replacing the copied cover
    Given I organize a group with a past huddl "Hands-on with Ash Framework"
    And that huddl has a cover image
    When I visit that huddl and choose to copy it
    And I replace the copied cover
    And I schedule the huddl
    Then the new huddl shows my replacement cover
    And the original cover is still available

  Scenario: A replacement cover that cannot be read leaves the copied cover
    Given I organize a group with a past huddl "Hands-on with Ash Framework"
    And that huddl has a cover image
    When I visit that huddl and choose to copy it
    And I replace the copied cover with a file that cannot be read
    Then the form shows an error beside the copied cover
    When I schedule the huddl
    Then the new huddl has its own copy of the cover image
